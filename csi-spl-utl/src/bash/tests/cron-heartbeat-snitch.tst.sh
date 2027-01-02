#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for rel-11: cron dead-man's snitch & heartbeat age monitor (SPL-2665)
# Tests do_cron_heartbeat_snitch and its beat wrapper against a fixture
# crontab, temp beat/log dirs, a stub pidfile and a stub spool-send; the live
# crontab and cron daemon are never read or changed.
#   1. Every beat fresh -> exits 0, all OK, no note
#   2. Period from schedule (13 schedules, incl. ranges, steps, lists, dow 7, @)
#   3. 1 min job: beat 360 s old is OK, 361 s is SILENT (60 s + 300 s grace)
#   4. Stale beat, DRY_RUN=1 -> exits 1, PLAN with schedule + last beat, no note
#   5. Stale beat, DRY_RUN=0 -> exits 1, one note to orchestrator, stamp
#   6. Same silent set again -> no second note
#   7. Cleared, DRY_RUN=0 -> exits 0, stamp removed
#   8. No beat: fresh log LOG-OK, old log LOG-STALE, none NO-DATA; exits 0
#   9. @reboot is BOOT; commented and untagged lines are skipped
#  10. Cron daemon down (pidfile names no cron) -> exits 1, note says down
#  11. Failed send -> exits 1, no stamp
#  12b. A line through cron-zone-gate.sh has the period of the gate's schedule
#  12. CRON_HB_PERIOD_OVERRIDES sets a gated line's period
#  13. --wrap runs the command, keeps its rc, writes the beat; the check reads it
#  14. --beat writes a beat; a bad call is a usage error (exit 2)
#  15. Default source runs only `crontab -l` (never writes a crontab)
#  16. 43-line crontab checked under CHS_TEST_MAX_MS of CPU time (default 250;
#      target 100). CPU, not wall: a loaded box stretches wall time 4x (sat
#      load ~42: 421 ms) while the work done stays the same.
#  17. Through the csi-spl-utl ./run harness -> exits 0
#  18. Box suspend, measured as the CLOCK_BOOTTIME - CLOCK_MONOTONIC gap
#      (seam CRON_HB_SUSPENDED_S / CRON_HB_BOOT_ID): a 5 min beat 1200 s old
#      with 670 s suspended since it is OK; no suspend, too little suspend,
#      another boot or an old beat without the field stays SILENT
#  19. --beat records the suspend gap and the boot id (seam and real clocks)
#  20. box-crons.manifest parity: MISSING, desk crontab, BOX_CRONS_SKIP
#  21. manifest roles: a row for other roles is SKIPPED (reason=roles)
#  22. SPL-8474: a job the CPU guard shed (its cron-no-stack.sh job named in
#      the shed file) reads SHED, not SILENT, and is not alerted; no shed
#      file, another job, or shed past max_shed_s stays SILENT
#  23. SPL-8474: land-train off the fresh dispatch holder's box, and
#      agy-cred-sync and grok-cred-sync without SPOOL_LOGIN_PEERS, missing,
#      are SKIPPED (reason=acts:...), never MISSING; on the holder's box /
#      with peers they are MISSING as before
#  24. a row paused by hand (#PAUSED-, SPL-8471) is PAUSED with its prefix,
#      never MISSING: no alert, no install advice that would start it again
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/cron-heartbeat-snitch.func.sh"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

BIN_DIR="$T/bin"
mkdir -p "$BIN_DIR" "$T/state/heartbeat" "$T/log" "$T/proc/4242"
SEND_LOG="$T/spool-send.log"
STAMP_FILE="$T/state/cron-heartbeat-snitch.stamp"
HB="$T/state/heartbeat"
TAB="$T/crontab"
NOW=1800000000

cat > "$BIN_DIR/spool-send.sh" << 'SEND_EOF'
#!/bin/bash
echo "CALL spool-send: $*" >> "$SEND_LOG"
SEND_EOF
printf '#!/bin/bash\nexit 1\n' > "$BIN_DIR/failing-send.sh"
cat > "$BIN_DIR/crontab" << 'CT_EOF'
#!/bin/bash
echo "$*" >> "$CT_ARGS"
cat "$CT_TAB"
CT_EOF
chmod +x "$BIN_DIR"/*
echo 4242 > "$T/crond.pid"
echo cron > "$T/proc/4242/comm"

export SEND_LOG
export CRON_HB_CRONTAB_FILE="$TAB"
export CRON_HB_STATE_DIR="$T/state"
export CRON_HB_STAMP_FILE="$STAMP_FILE"
export CRON_HB_ALERT_SEND_BIN="$BIN_DIR/spool-send.sh"
export CRON_HB_PIDFILE="$T/crond.pid"
export CRON_HB_PROC_DIR="$T/proc"
export CRON_HB_NOW=$NOW
export DEV_BOX="PC"
export SPOOL_ROOT="$T/spool"
unset CRON_NO_STACK_SHED_FILE CRON_HB_SHED_FILE CRON_HB_LEASE_DIR LEASE_MACHINE LEASE_STALE SPOOL_LOGIN_PEERS SPOOL_BOX_ENV
unset SPOOL_AGENT_ID CRON_HB_ALERT_FROM CRON_HB_DIR CRON_HB_PERIOD_OVERRIDES SPL_STATE_DIR BOX_CRONS_SKIP CRON_HB_MANIFEST_SKIP BOX_CRONS_ROLES CRON_HB_BOX_ROLES

# beat <tag> <age_s> [rc]: a beat file aged <age_s> before NOW
beat() {
  printf 'ts=%s rc=%s\n' "$((NOW - $2))" "${3:-0}" > "$HB/${1//\//_}"
  touch -d "@$((NOW - $2))" "$HB/${1//\//_}"
}

cat > "$TAB" << EOF
SHELL=/bin/bash
# a comment
* * * * * /bin/bash '/x/gc-cron.sh' >> '$T/log/gc.log' 2>&1 # csi-spl:box-cron:gc
*/5 * * * * cd /x && ./run -a do_a >> $T/log/a.out 2>&1 # csi-spl:five
0 5 * * * /x/daily.sh >> $T/log/daily.out 2>&1 # csi-spl:daily
@reboot sleep 5; /x/boot.sh >> $T/log/boot.out 2>&1 # csi-spl:boot
#* * * * * /x/disabled.sh # csi-spl:disabled
* * * * * /x/untagged.sh >> $T/log/u.out 2>&1
EOF

run_check() {
  local dry="$1"
  (
    # shellcheck source=/dev/null
    source "$FUNC_SH"
    DRY_RUN="$dry" do_cron_heartbeat_snitch
  )
}

fresh_all() { beat box-cron:gc 30; beat five 200; beat daily 3600; }

# 1. Every beat fresh
fresh_all
rm -f "$SEND_LOG" "$STAMP_FILE"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"lines=4 ok=3 silent=0"* && "$out" == *"daemon=up"* && ! -f "$SEND_LOG" ]]; then
  pass "1. every beat fresh exits 0, 3 OK + 1 BOOT, no note"
else
  fail "1. every beat fresh (rc=$rc, out=$out)"
fi

# 2. Period from schedule
(
  # shellcheck source=/dev/null
  source "$FUNC_SH"
  declare -A _CHS_PCACHE=()
  bad=""
  while IFS='|' read -r sched want; do
    read -r a b c d e <<< "$sched"
    _chs_period "$a" "$b" "$c" "$d" "$e"
    [[ "$_CHS_PERIOD" == "$want" ]] || bad+=" [$sched]=$_CHS_PERIOD!=$want"
  done << 'P_EOF'
* * * * *|60
*/5 * * * *|300
1-59/5 * * * *|300
7-59/15 * * * *|900
7,37 * * * *|1800
23 * * * *|3600
0 5 * * *|86400
*/15 8-19 * * *|44100
0 17 * * 5|604800
23 4 * * 0|604800
30 9 * * 1,3|432000
0 9 * * 0,7|604800
0 0 1 * *|2678400
P_EOF
  [[ -z "$bad" ]] && echo OK || echo "BAD$bad"
) > "$T/p.out" 2>&1
if [[ "$(cat "$T/p.out")" == "OK" ]]; then
  pass "2. 13 schedules give the longest gap between runs (steps, ranges, lists, dow 0/7, dom)"
else
  fail "2. periods: $(cat "$T/p.out")"
fi

# 3. Grace boundary for a 1 min job
beat box-cron:gc 360
out=$(run_check 1 2>&1); rc=$?
beat box-cron:gc 361
out2=$(run_check 1 2>&1); rc2=$?
if [[ $rc -eq 0 && "$out" == *"OK        box-cron:gc"* && $rc2 -eq 1 && "$out2" == *"SILENT    box-cron:gc"* \
   && "$out2" == *"period=60s grace=300s source=hb age=361s"* ]]; then
  pass "3. 1 min job: 360 s OK, 361 s SILENT (60 s period + 300 s grace)"
else
  fail "3. grace boundary (rc=$rc rc2=$rc2, out2=$out2)"
fi

# 4. Stale beat, DRY_RUN=1
rm -f "$SEND_LOG" "$STAMP_FILE"
beat box-cron:gc 900
out=$(run_check 1 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"PLAN note to orchestrator"* \
   && "$out" == *'box-cron:gc: schedule "* * * * *", last beat 15m ago'* \
   && ! -f "$SEND_LOG" && ! -f "$STAMP_FILE" ]]; then
  pass "4. stale beat in DRY_RUN=1 exits 1, plans a note naming schedule and last beat, sends nothing"
else
  fail "4. stale DRY_RUN=1 (rc=$rc, out=$out)"
fi

# 5. Stale beat, DRY_RUN=0
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 && -f "$STAMP_FILE" ]] \
   && grep -q -- "--from cron-heartbeat-snitch@PC --to orchestrator --kind note --task cron-heartbeat-snitch" "$SEND_LOG" \
   && grep -q "Silent jobs: 1" "$SEND_LOG" && grep -q "restarts nothing" "$SEND_LOG"; then
  pass "5. stale beat in DRY_RUN=0 sends one note and writes the stamp"
else
  fail "5. stale DRY_RUN=0 (rc=$rc, out=$out)"
fi

# 6. Same set again
: > "$SEND_LOG"
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 && ! -s "$SEND_LOG" && "$out" == *"alert already sent"* ]]; then
  pass "6. the same silent set is not alerted twice"
else
  fail "6. same set (rc=$rc, out=$out)"
fi

# 7. Cleared
fresh_all
out=$(run_check 0 2>&1); rc=$?
if [[ $rc -eq 0 && ! -f "$STAMP_FILE" ]]; then
  pass "7. a cleared set exits 0 and removes the stamp"
else
  fail "7. cleared (rc=$rc, out=$out)"
fi

# 8. No beat: log fallback, never alerted
rm -f "$HB"/* "$SEND_LOG"
beat box-cron:gc 10
touch -d "@$((NOW - 100))" "$T/log/a.out"
touch -d "@$((NOW - 200000))" "$T/log/daily.out"
out=$(run_check 0 2>&1); rc=$?
mv "$T/log/a.out" "$T/log/a.gone"
out2=$(run_check 0 2>&1)
mv "$T/log/a.gone" "$T/log/a.out"
if [[ $rc -eq 0 && "$out" == *"LOG-OK    five"*"source=log age=100s"* && "$out" == *"LOG-STALE daily"* \
   && "$out" == *"log_ok=1 log_stale=1"* && "$out2" == *"NO-DATA   five"* && ! -f "$SEND_LOG" ]]; then
  pass "8. without a beat: fresh log LOG-OK, old log LOG-STALE, none NO-DATA; exits 0, no note"
else
  fail "8. log fallback (rc=$rc, out=$out, out2=$out2)"
fi

# 9. @reboot, comments, untagged
if [[ "$out" == *"BOOT      boot"* && "$out" != *"disabled"* && "$out" != *"untagged"* && "$out" == *"lines=4 "* ]]; then
  pass "9. @reboot is BOOT; the commented and the untagged line are skipped"
else
  fail "9. line selection (out=$out)"
fi

# 10. Cron daemon down
fresh_all
rm -f "$SEND_LOG" "$STAMP_FILE"
echo bash > "$T/proc/4242/comm"
out=$(run_check 0 2>&1); rc=$?
echo cron > "$T/proc/4242/comm"
out2=$(CRON_HB_PIDFILE="$T/missing.pid" CRON_HB_PGREP_BIN=false run_check 1 2>&1); rc2=$?
if [[ $rc -eq 1 && "$out" == *"daemon=down"* ]] && grep -q "Cron daemon: down" "$SEND_LOG" \
   && [[ $rc2 -eq 1 && "$out2" == *"daemon=down"* ]]; then
  pass "10. a pidfile naming no cron (or no pidfile and no process) is daemon=down, exits 1, alerted"
else
  fail "10. daemon down (rc=$rc rc2=$rc2, out=$out)"
fi

# 11. Failed send
rm -f "$STAMP_FILE"
beat five 5000
out=$(CRON_HB_ALERT_SEND_BIN="$BIN_DIR/failing-send.sh" run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 && ! -f "$STAMP_FILE" && "$out" == *"failed to send spool note"* ]]; then
  pass "11. a failed send logs it and writes no stamp, so the next run retries"
else
  fail "11. failed send (rc=$rc, out=$out)"
fi

# 12. Period override
out=$(CRON_HB_PERIOD_OVERRIDES="five=604800 other=1" run_check 1 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"OK        five"*"period=604800s"* ]]; then
  pass "12. CRON_HB_PERIOD_OVERRIDES gives a self-gated line its real period"
else
  fail "12. override (rc=$rc, out=$out)"
fi

# 12b. SPL-7992: a line that ticks hourly through cron-zone-gate.sh has the
# period of the gate's schedule, not of its tick; its job name stays readable
printf "%s\n" "17 * * * * /o/src/bash/scripts/cron-zone-gate.sh Europe/Helsinki '17 7 * * *' /o/src/bash/scripts/cron-no-stack.sh /v/a.lock /bin/bash '/o/x-cron.sh' >> '/v/a.log' 2>&1 # csi-spl:gated" \
  "17 * * * * /o/x-cron.sh # csi-spl:hourly" >"$T/gated.tab"
out=$(source "$FUNC_SH"; _chs_read_lines "$(cat "$T/gated.tab")"; echo "${_CHS_PERIODS[*]}|${_CHS_SCHEDS[0]}|${_CHS_JOBS[0]}|${_CHS_LOGS[0]}")
if [[ "$out" == "86400 3600|17 7 * * *|x-cron.sh|/v/a.log" ]]; then
  pass "12b. a zone-gated line has the gate's period (daily), a plain hourly line 1 h"
else
  fail "12b. gated line ($out)"
fi

# 13. --wrap keeps the rc and writes the beat
rm -f "$HB/five"
bash "$FUNC_SH" --wrap five -- bash -c 'echo job-ran; exit 3' > "$T/wrap.out" 2>&1; wrc=$?
out=$(CRON_HB_NOW="$(date +%s)" run_check 1 2>&1)
if [[ $wrc -eq 3 && "$(cat "$T/wrap.out")" == "job-ran" ]] && grep -q 'rc=3' "$HB/five" \
   && [[ "$out" == *"OK        five"*"source=hb"*"rc=3"* ]]; then
  pass "13. --wrap runs the job, exits with its rc 3, writes the beat; the check reads rc=3"
else
  fail "13. --wrap (wrc=$wrc, beat=$(cat "$HB/five" 2>&1), out=$out)"
fi

# 14. --beat and usage errors
CRON_HB_DIR="$T/hb2" bash "$FUNC_SH" --beat box-cron:x 0; brc=$?
bash "$FUNC_SH" --wrap five > /dev/null 2>&1; urc=$?
bash "$FUNC_SH" > /dev/null 2>&1; urc2=$?
if [[ $brc -eq 0 && -f "$T/hb2/box-cron:x" && $urc -eq 2 && $urc2 -eq 2 ]]; then
  pass "14. --beat writes <dir>/<tag>; --wrap without a command and no mode exit 2"
else
  fail "14. --beat/usage (brc=$brc urc=$urc urc2=$urc2)"
fi

# 15. Default source: crontab -l only
export CT_ARGS="$T/crontab.args" CT_TAB="$TAB"
fresh_all
out=$(PATH="$BIN_DIR:$PATH" CRON_HB_CRONTAB_FILE="" CRON_HB_MANIFEST=none run_check 1 2>&1); rc=$?
if [[ $rc -eq 0 && "$(sort -u "$CT_ARGS")" == "-l" && "$out" == *"lines=4 "* ]]; then
  pass "15. without CRON_HB_CRONTAB_FILE it runs only 'crontab -l' (read-only)"
else
  fail "15. crontab -l (rc=$rc, args=$(cat "$CT_ARGS" 2>&1), out=$out)"
fi

# 16. A 43-line crontab under the time bound
max_ms="${CHS_TEST_MAX_MS:-250}"
big="$T/crontab.big"
scheds=('* * * * *' '*/5 * * * *' '1-59/5 * * * *' '7-59/15 * * * *' '23 * * * *' '0 5 * * *' '7,37 * * * *' '*/10 * * * *' '0 17 * * 5')
: > "$big"
for i in $(seq 1 43); do
  s="${scheds[$((i % ${#scheds[@]}))]}"
  printf "%s cd /x && git fetch -q origin master; ENV=prd /x/job-%s.sh >> %s/log/job-%s.out 2>&1 # csi-spl:job-%s\n" "$s" "$i" "$T" "$i" "$i" >> "$big"
  (( i % 2 )) && beat "job-$i" 30
  (( i % 3 )) && touch -d "@$((NOW - 30))" "$T/log/job-$i.out"
done
# user+sys of the check and its children; wall elapsed_ms is only reported
TIMEFORMAT='%3U %3S'
{ time { out=$(CRON_HB_CRONTAB_FILE="$big" run_check 1 2>&1); rc=$?; }; } 2> "$T/cpu16"
unset TIMEFORMAT
cpu_ms=$(awk 'NF == 2 { printf "%d", ($1 + $2) * 1000 }' "$T/cpu16")
ms=$(sed -n 's/.*elapsed_ms=\([0-9]*\).*/\1/p' <<< "$out")
if [[ $rc -eq 0 && "$out" == *"lines=43 "* && -n "$cpu_ms" && "$cpu_ms" -lt "$max_ms" ]]; then
  pass "16. 43 tagged lines checked in ${cpu_ms} ms CPU (< ${max_ms}; target 100; wall ${ms} ms)"
else
  fail "16. 43 lines (rc=$rc, cpu_ms=$cpu_ms, wall ms=$ms, time=$(cat "$T/cpu16"), out=$(tail -n 2 <<< "$out"))"
fi

# 17. Through ./run
fresh_all
out=$(cd "$UTL_ROOT" && DRY_RUN=1 ./run -a do_cron_heartbeat_snitch 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"cron-heartbeat-snitch: lines=4 ok=3"* ]]; then
  pass "17. ./run -a do_cron_heartbeat_snitch exits 0"
else
  fail "17. ./run harness (rc=$rc, out=$out)"
fi

# 18. Box suspend: the lid case of the finding (suspend 09:44:43, resume
# 09:55:53, so 670 s; the */5 beat of 09:40 read at 10:00 is 1200 s old).
# Signal: CLOCK_BOOTTIME - CLOCK_MONOTONIC, the kernel's own count of time
# suspended since boot, readable by any user; a journal scan needs the
# journal group and costs a read per check.
# beat_s <tag> <age_s> <suspended_s at the beat> <boot id>
beat_s() {
  printf 'ts=%s rc=0 susp=%s boot=%s\n' "$((NOW - $2))" "$3" "$4" > "$HB/${1//\//_}"
  touch -d "@$((NOW - $2))" "$HB/${1//\//_}"
}
fresh_all
rm -f "$SEND_LOG" "$STAMP_FILE"
beat_s five 1200 100 boot-a
o_susp=$(CRON_HB_SUSPENDED_S=770 CRON_HB_BOOT_ID=boot-a run_check 1 2>&1); r_susp=$?
o_none=$(CRON_HB_SUSPENDED_S=100 CRON_HB_BOOT_ID=boot-a run_check 1 2>&1); r_none=$?
o_part=$(CRON_HB_SUSPENDED_S=200 CRON_HB_BOOT_ID=boot-a run_check 1 2>&1); r_part=$?
o_boot=$(CRON_HB_SUSPENDED_S=770 CRON_HB_BOOT_ID=boot-b run_check 1 2>&1); r_boot=$?
beat five 1200
o_old=$(CRON_HB_SUSPENDED_S=770 CRON_HB_BOOT_ID=boot-a run_check 1 2>&1); r_old=$?
if [[ $r_susp -eq 0 && "$o_susp" == *"OK        five"*"age=1200s rc=0 suspended=670s"* && "$o_susp" == *"silent=0"* \
   && $r_none -eq 1 && "$o_none" == *"SILENT    five"* \
   && $r_part -eq 1 && "$o_part" == *"SILENT    five"*"suspended=100s"* \
   && $r_boot -eq 1 && "$o_boot" == *"SILENT    five"* && $r_old -eq 1 && "$o_old" == *"SILENT    five"* ]]; then
  pass "18. suspend (BOOTTIME-MONOTONIC gap): 1200 s beat with 670 s suspended is OK; no, partial, other-boot or unrecorded suspend stays SILENT"
else
  fail "18. suspend (r=$r_susp/$r_none/$r_part/$r_boot/$r_old, susp=$o_susp, part=$o_part)"
fi

# 19. The beat records the gap and the boot id: from the seam, and from the
# real clocks (a number) when no seam is set
CRON_HB_DIR="$T/hb3" CRON_HB_SUSPENDED_S=42 CRON_HB_BOOT_ID=boot-x bash "$FUNC_SH" --beat five 0; b1=$?
CRON_HB_DIR="$T/hb4" bash "$FUNC_SH" --beat five 0; b2=$?
seam_re='^ts=[0-9]+ rc=0 susp=42 boot=boot-x$' real_re='^ts=[0-9]+ rc=0 susp=[0-9]+ boot=[0-9a-f-]+$'
if [[ $b1 -eq 0 && "$(cat "$T/hb3/five")" =~ $seam_re && $b2 -eq 0 && "$(cat "$T/hb4/five")" =~ $real_re ]]; then
  pass "19. --beat writes susp=<suspended s> boot=<boot id>, from the seam and from the real clocks"
else
  fail "19. beat fields (b1=$b1 b2=$b2, seam=$(cat "$T/hb3/five" 2>&1), real=$(cat "$T/hb4/five" 2>&1))"
fi


# 20. SPL-7068 Fix 1: manifest parity check fails when any box-crons.manifest
# row has no active crontab line (checks running user + desk user crontabs).
MAN20="$T/box-crons.manifest"
cat > "$MAN20" << 'EOF_M20'
# fixture manifest
gc                | * * * * * | src/bash/scripts/gc-cron.sh               | gc/cron.log               |
paused-seats-free | * * * * * | src/bash/scripts/paused-seats-free-cron.sh | paused-seats-free/cron.log | | desk
EOF_M20
fresh_all
rm -f "$SEND_LOG" "$STAMP_FILE"
out=$(CRON_HB_MANIFEST="$MAN20" run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"MISSING   box-cron:paused-seats-free"* && "$out" == *"missing=1"* ]]    && grep -q "Missing manifest crons: 1" "$SEND_LOG" && grep -q "box-cron:paused-seats-free" "$SEND_LOG"; then
  pass "20a. missing manifest row (paused-seats-free) -> MISSING, exits 1, alerts orchestrator"
else
  fail "20a. missing manifest row (rc=$rc, out=$out, send=$(cat "$SEND_LOG" 2>&1))"
fi
# 20b. when the desk user's crontab holds paused-seats-free -> exits 0, missing=0
DTAB20="$T/desk-crontab"
echo "* * * * * /bin/bash '/x/paused-seats-free-cron.sh' >> '/var/x/cron.log' 2>&1 # csi-spl:box-cron:paused-seats-free" > "$DTAB20"
out=$(CRON_HB_MANIFEST="$MAN20" CRON_HB_DESK_CRONTAB_FILE="$DTAB20" run_check 0 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"missing=0"* && "$out" != *"MISSING"* ]]; then
  pass "20b. manifest row present in desk crontab -> exits 0, missing=0"
else
  fail "20b. desk crontab row (rc=$rc, out=$out)"
fi
# 20c. commented-out line in crontab still counts as MISSING
echo "#* * * * * /bin/bash '/x/paused-seats-free-cron.sh' >> '/var/x/cron.log' 2>&1 # csi-spl:box-cron:paused-seats-free" > "$DTAB20"
out=$(CRON_HB_MANIFEST="$MAN20" CRON_HB_DESK_CRONTAB_FILE="$DTAB20" run_check 1 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"MISSING   box-cron:paused-seats-free"* ]]; then
  pass "20c. commented-out manifest row still reads MISSING and exits 1"
else
  fail "20c. commented row (rc=$rc, out=$out)"
fi
# 20d. RED CONTROL: CRON_HB_MANIFEST=none skips the manifest check (exits 0 despite missing row)
out=$(CRON_HB_MANIFEST=none run_check 1 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" != *"MISSING"* ]]; then
  pass "20d. RED CONTROL: with CRON_HB_MANIFEST=none, missing row is not flagged (rc 0)"
else
  fail "20d. red control (rc=$rc, out=$out)"
fi
# 20e. box-aware BOX_CRONS_SKIP (from box.env, both export and plain forms,
# or CRON_HB_MANIFEST_SKIP): opted-out row is SKIPPED (rc 0), while non-skipped
# missing row still fails (rc 1).
printf 'export BOX_CRONS_SKIP="paused-seats-free" # box-local opt-out\n' > "$T/box20.env"
out=$(CRON_HB_MANIFEST="$MAN20" SPOOL_BOX_ENV="$T/box20.env" run_check 1 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"SKIPPED   box-cron:paused-seats-free"* && "$out" == *"missing=0"* ]]; then
  pass "20e. export BOX_CRONS_SKIP in box.env skips box-specific row (rc 0, SKIPPED)"
else
  fail "20e. box.env export skip (rc=$rc, out=$out)"
fi
printf 'BOX_CRONS_SKIP=paused-seats-free # plain unquoted form\n' > "$T/box20-plain.env"
out=$(CRON_HB_MANIFEST="$MAN20" SPOOL_BOX_ENV="$T/box20-plain.env" run_check 1 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"SKIPPED   box-cron:paused-seats-free"* && "$out" == *"missing=0"* ]]; then
  pass "20e2. plain unquoted BOX_CRONS_SKIP with inline comment in box.env skips box-specific row (rc 0, SKIPPED)"
else
  fail "20e2. box.env plain skip (rc=$rc, out=$out)"
fi
printf 'BOX_CRONS_SKIP=tax-sync,outlook-import\n' > "$T/box20b.env"
out=$(CRON_HB_MANIFEST="$MAN20" SPOOL_BOX_ENV="$T/box20b.env" run_check 1 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"MISSING   box-cron:paused-seats-free"* ]]; then
  pass "20f. RED CONTROL: BOX_CRONS_SKIP for other rows still flags missing paused-seats-free (rc 1)"
else
  fail "20f. red control skip (rc=$rc, out=$out)"
fi
out=$(CRON_HB_MANIFEST="$MAN20" SPOOL_BOX_ENV="$T/box20.env" CRON_HB_MANIFEST_SKIP="" run_check 1 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"MISSING   box-cron:paused-seats-free"* ]]; then
  pass "20g. explicit empty CRON_HB_MANIFEST_SKIP overrides box.env opt-out (rc 1)"
else
  fail "20g. empty override (rc=$rc, out=$out)"
fi
# 20h. box.env path base matches box_crons_check: SPOOL_LIVE_ROOT beats SPOOL_ROOT
mkdir -p "$T/live20" "$T/root20"
printf 'export BOX_CRONS_SKIP=paused-seats-free\n' > "$T/live20/box.env"
printf 'BOX_CRONS_SKIP=tax-sync\n' > "$T/root20/box.env"
out=$(CRON_HB_CRONTAB_FILE="" SPOOL_TEST=0 SPOOL_BOX_ENV="" SPOOL_LIVE_ROOT="$T/live20" SPOOL_ROOT="$T/root20" bash -c 'source "$1"; _chs_manifest_skip' _ "$FUNC_SH")
if [[ "$out" == "paused-seats-free" ]]; then
  pass "20h. _chs_manifest_skip prefers SPOOL_LIVE_ROOT over SPOOL_ROOT (matches spl_box_key)"
else
  fail "20h. live root base (got=$out)"
fi

# 21. SPL-7525: a row of the real manifest with `roles` (tax-sync: finance,
# reverse-tunnel: tunnel, cpu-guard: cpu-guard) is not this box's when its
# BOX_CRONS_ROLES names none of them: missing, it is SKIPPED (reason=roles),
# never MISSING; a row with no roles (gc's sibling ci-red-note) still is.
MAN21="$(dirname "$FUNC_SH")/../../../../csi-spl-orc/cnf/box-crons/box-crons.manifest"
fresh_all
out=$(CRON_HB_MANIFEST="$MAN21" CRON_HB_BOX_ROLES="" run_check 1 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" != *"MISSING   box-cron:tax-sync "* && "$out" != *"MISSING   box-cron:reverse-tunnel "* \
   && "$out" != *"MISSING   box-cron:cpu-guard "* && "$out" == *"SKIPPED   box-cron:tax-sync"*"reason=roles:finance"* \
   && "$out" == *"MISSING   box-cron:ci-red-note "* ]]; then
  pass "21a. box with no roles: the role rows are SKIPPED (reason=roles), a plain row still MISSING"
else
  fail "21a. roles skip (rc=$rc, out=$out)"
fi
out=$(CRON_HB_MANIFEST="$MAN21" CRON_HB_BOX_ROLES="tunnel, finance" run_check 1 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"MISSING   box-cron:tax-sync "* && "$out" == *"MISSING   box-cron:reverse-tunnel "* \
   && "$out" == *"SKIPPED   box-cron:cpu-guard"*"reason=roles:cpu-guard"* ]]; then
  pass "21b. RED CONTROL: a box with roles finance+tunnel still calls tax-sync and reverse-tunnel MISSING"
else
  fail "21b. roles red control (rc=$rc, out=$out)"
fi
printf 'BOX_CRONS_ROLES=finance # box-local\n' > "$T/box21.env"
out=$(CRON_HB_MANIFEST="$MAN21" SPOOL_BOX_ENV="$T/box21.env" run_check 1 2>&1); rc=$?
if [[ "$out" == *"MISSING   box-cron:tax-sync "* && "$out" == *"SKIPPED   box-cron:reverse-tunnel"*"reason=roles:tunnel"* ]]; then
  pass "21c. BOX_CRONS_ROLES from box.env decides the rows (finance: tax-sync MISSING, reverse-tunnel SKIPPED)"
else
  fail "21c. box.env roles (rc=$rc, out=$out)"
fi

# 22. SPL-8474: shed by the CPU guard is SHED, not SILENT. The deb case:
# rel-tmux-health shed 21:33-21:40Z, read at 21:40 (beat 420 s old, a 1 min
# job's limit is 360 s). cpu-guard writes the shed file, cron-no-stack.sh
# reads it; the check reads the same file.
TAB22="$T/crontab22" SHED22="$T/shed22"
cat > "$TAB22" << EOF_T22
* * * * * /x/cron-no-stack.sh /x/l/rel-tmux-health.cron.lock /bin/bash '/x/rel-tmux-health-cron.sh' >> '$T/log/th.log' 2>&1 # csi-spl:box-cron:rel-tmux-health
* * * * * /x/cron-no-stack.sh /x/l/other.cron.lock /bin/bash '/x/other-cron.sh' >> '$T/log/o.log' 2>&1 # csi-spl:box-cron:other
EOF_T22
printf '# by=cpu-guard box=PC at=2026-12-18T21:33:00Z pct=95 high=80 max_shed_s=3600\nrel-tmux-health-cron.sh\nlane-rotate-cron.sh\n' > "$SHED22"
beat box-cron:rel-tmux-health 420; beat box-cron:other 420
rm -f "$SEND_LOG" "$STAMP_FILE"
out=$(CRON_HB_CRONTAB_FILE="$TAB22" CRON_HB_SHED_FILE="$SHED22" CRON_HB_MANIFEST=none run_check 0 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"SHED      box-cron:rel-tmux-health"*"shed=$SHED22 since=2026-12-18T21:33:00Z"* \
   && "$out" == *"SILENT    box-cron:other "* && "$out" == *"silent=1 shed=1"* ]] \
   && grep -q "box-cron:other" "$SEND_LOG" && ! grep -q "rel-tmux-health" "$SEND_LOG"; then
  pass "22a. a shed job reads SHED (shed file, since) and is not alerted; an unshed silent job still is"
else
  fail "22a. shed job (rc=$rc, out=$out, send=$(cat "$SEND_LOG" 2>&1))"
fi
out=$(CRON_HB_CRONTAB_FILE="$TAB22" CRON_HB_SHED_FILE="$T/no-such-shed" CRON_HB_MANIFEST=none run_check 1 2>&1); rc=$?
if [[ $rc -eq 1 && "$out" == *"SILENT    box-cron:rel-tmux-health "* && "$out" == *"silent=2 shed=0"* ]]; then
  pass "22b. RED CONTROL: no shed file, the same 420 s beat is SILENT"
else
  fail "22b. no shed file (rc=$rc, out=$out)"
fi
# the default path, as cron-no-stack.sh: CRON_NO_STACK_SHED_FILE, else $SPOOL_ROOT/.cpu-guard/shed
mkdir -p "$SPOOL_ROOT/.cpu-guard" && cp "$SHED22" "$SPOOL_ROOT/.cpu-guard/shed"
out=$(CRON_HB_CRONTAB_FILE="$TAB22" CRON_HB_MANIFEST=none run_check 1 2>&1); rc=$?
rm -f "$SPOOL_ROOT/.cpu-guard/shed"
if [[ "$out" == *"SHED      box-cron:rel-tmux-health"*"shed=$SPOOL_ROOT/.cpu-guard/shed"* ]]; then
  pass "22c. the default shed file is \$SPOOL_ROOT/.cpu-guard/shed, as cron-no-stack.sh"
else
  fail "22c. default shed path (rc=$rc, out=$out)"
fi
# max_shed_s 600: the job runs once anyway past 600 s (SHED-OVERDUE), so a
# beat 1000 s old (> 600 + 360) is silent; 900 s old is still SHED
sed 's/max_shed_s=3600/max_shed_s=600/' "$SHED22" > "$T/shed22b"
beat box-cron:rel-tmux-health 1000
out=$(CRON_HB_CRONTAB_FILE="$TAB22" CRON_HB_SHED_FILE="$T/shed22b" CRON_HB_MANIFEST=none run_check 1 2>&1); rc=$?
beat box-cron:rel-tmux-health 900
out2=$(CRON_HB_CRONTAB_FILE="$TAB22" CRON_HB_SHED_FILE="$T/shed22b" CRON_HB_MANIFEST=none run_check 1 2>&1)
if [[ $rc -eq 1 && "$out" == *"SILENT    box-cron:rel-tmux-health "* && "$out2" == *"SHED      box-cron:rel-tmux-health"* ]]; then
  pass "22d. shed past max_shed_s + limit is SILENT again (1000 s), within it SHED (900 s)"
else
  fail "22d. max_shed_s (rc=$rc, out=$out, out2=$out2)"
fi
# no at= in the header: since is the shed file's mtime, UTC
printf '# by=cpu-guard\nrel-tmux-health-cron.sh\n' > "$T/shed22c"
touch -d "@$((NOW - 400))" "$T/shed22c"
beat box-cron:rel-tmux-health 420
want="$(date -u -d "@$((NOW - 400))" +%Y-%m-%dT%H:%M:%SZ)"
out=$(CRON_HB_CRONTAB_FILE="$TAB22" CRON_HB_SHED_FILE="$T/shed22c" CRON_HB_MANIFEST=none run_check 1 2>&1)
if [[ "$out" == *"SHED      box-cron:rel-tmux-health"*"since=$want"* ]]; then
  pass "22e. a header with no at=: since is the shed file's mtime ($want)"
else
  fail "22e. since from mtime (want=$want, out=$out)"
fi
# the job name, as cron-no-stack.sh takes it: the command's basename, or the
# script's after bash / sh; a line not through cron-no-stack.sh has none
# shellcheck disable=SC2016
jobs22="$(bash -c 'source "$1"
for c in "/x/cron-no-stack.sh /l/a.lock /x/y-cron.sh >> /l/y.log" \
         "/x/cron-no-stack.sh /l/a.lock sh /x/z-cron.sh" \
         "/x/cron-no-stack.sh /l/a.lock /bin/bash '"'"'/x/q-cron.sh'"'"' >> '"'"'/l/q.log'"'"'" \
         "/bin/bash /x/plain-cron.sh >> /l/p.log"; do _chs_job "$c"; printf "[%s]" "$_CHS_JOB"; done' _ "$FUNC_SH")"
if [[ "$jobs22" == "[y-cron.sh][z-cron.sh][q-cron.sh][]" ]]; then
  pass "22f. job names: direct, after sh, after bash (quoted), none without cron-no-stack.sh"
else
  fail "22f. job names (got=$jobs22)"
fi

# 23. SPL-8474: rows that act only where a run-time rule holds. land-train
# acts only on the fresh dispatch lease holder's box; agy-cred-sync and
# grok-cred-sync only where box.env names SPOOL_LOGIN_PEERS. Missing
# elsewhere: SKIPPED, never MISSING.
MAN23="$T/box-crons23.manifest" L23="$T/lease23"
cat > "$MAN23" << 'EOF_M23'
gc            | * * * * * | src/bash/scripts/gc-cron.sh            | gc/cron.log            |
land-train    | * * * * * | src/bash/scripts/land-train-cron.sh    | land-train/cron.log    | | desk:any
agy-cred-sync | * * * * * | src/bash/scripts/agy-cred-sync-cron.sh | agy-cred-sync/cron.log |
grok-cred-sync | * * * * * | src/bash/scripts/grok-cred-sync-cron.sh | grok-cred-sync/cron.log |
plain-row     | * * * * * | src/bash/scripts/plain-row-cron.sh     | plain-row/cron.log     |
EOF_M23
mkdir -p "$L23"
printf 'LEASE_MACHINE=deb\n' > "$L23/lease.conf"
printf 'BOX_CRONS_ROLES=tunnel\n' > "$T/box23.env"
printf 'BOX_CRONS_ROLES=tunnel\nSPOOL_LOGIN_PEERS=sat=u@sat\n' > "$T/box23p.env"
fresh_all
run23() { CRON_HB_MANIFEST="$MAN23" CRON_HB_LEASE_DIR="$L23" SPOOL_BOX_ENV="$1" run_check 1 2>&1; }
printf 'c-003@sat %s\n' "$((NOW - 30))" > "$L23/lease"
out=$(run23 "$T/box23.env"); rc=$?
if [[ $rc -eq 1 && "$out" == *"SKIPPED   box-cron:land-train"*"reason=acts:lease-holder:held-on-sat"* \
   && "$out" == *"SKIPPED   box-cron:agy-cred-sync"*"reason=acts:login-peers:none"* \
   && "$out" == *"SKIPPED   box-cron:grok-cred-sync"*"reason=acts:login-peers:none"* \
   && "$out" == *"MISSING   box-cron:plain-row "* && "$out" == *"missing=1"* ]]; then
  pass "23a. holder on another box, no login peers: land-train, agy and grok SKIPPED, a plain row MISSING"
else
  fail "23a. acts skip (rc=$rc, out=$out)"
fi
printf 'c-001@deb %s\n' "$((NOW - 30))" > "$L23/lease"
out=$(run23 "$T/box23p.env"); rc=$?
if [[ $rc -eq 1 && "$out" == *"MISSING   box-cron:land-train "* && "$out" == *"MISSING   box-cron:agy-cred-sync "* \
   && "$out" == *"MISSING   box-cron:grok-cred-sync "* && "$out" == *"missing=4"* ]]; then
  pass "23b. RED CONTROL: on the holder's box with login peers the three rows are MISSING"
else
  fail "23b. acts red control (rc=$rc, out=$out)"
fi
# SPL-9201: the peers and the roles come from the cnf, box.env names neither
printf '%s\n' '{"env":{"box":{"login_check":{"refresher_role":"tunnel","peers":["peer-b=u@b"]},"auth_replicator":{"trust":{"source":"desk-s","replicas":["desk-r"]}}}}}' > "$T/cnf23.json"
out=$(SPL_BOX_CNF_JSON="$T/cnf23.json" run23 "$T/box23.env")
if [[ "$out" == *"MISSING   box-cron:agy-cred-sync "* && "$out" == *"MISSING   box-cron:grok-cred-sync "* ]]; then
  pass "23d. the refresher with no SPOOL_LOGIN_PEERS in box.env: the cnf's peers make the two rows MISSING"
else
  fail "23d. cnf peers (out=$out)"
fi
printf 'pub-row | * * * * * | src/bash/scripts/pub-row-cron.sh | pub-row/cron.log | | | login-replica\n' > "$T/man23r"
printf 'SPOOL_DESK_BOX=desk-r\n' > "$T/box23r.env"; printf 'SPOOL_DESK_BOX=desk-x\n' > "$T/box23x.env"
out=$(MAN23="$T/man23r" SPL_BOX_CNF_JSON="$T/cnf23.json" run23 "$T/box23r.env")
out2=$(MAN23="$T/man23r" SPL_BOX_CNF_JSON="$T/cnf23.json" run23 "$T/box23x.env")
if [[ "$out" == *"MISSING   box-cron:pub-row "* && "$out2" == *"SKIPPED   box-cron:pub-row"*"reason=roles:login-replica"* ]]; then
  pass "23e. a desk the cnf trusts lacks a login-replica row: MISSING; an untrusted one: SKIPPED"
else
  fail "23e. cnf roles (trusted=$out, untrusted=$out2)"
fi
printf 'c-001 %s\n' "$((NOW - 30))" > "$L23/lease"
out=$(run23 "$T/box23.env")
printf 'c-001@deb %s\n' "$((NOW - 1000))" > "$L23/lease"
out2=$(run23 "$T/box23.env")
rm -f "$L23/lease"
out3=$(run23 "$T/box23.env")
if [[ "$out" == *"MISSING   box-cron:land-train "* && "$out2" == *"SKIPPED   box-cron:land-train"*"reason=acts:lease-holder:no-fresh-lease"* \
   && "$out3" == *"SKIPPED   box-cron:land-train"*"no-fresh-lease"* ]]; then
  pass "23c. a bare fresh holder (one machine) is this box: MISSING; a stale or no lease: SKIPPED"
else
  fail "23c. lease forms (bare=$out, stale=$out2, none=$out3)"
fi
# the rule names rows of the real manifest, with no roles (a roles value would
# change what installs where; these rows install on every box)
roles23="$(awk -F'|' '{n=$1; gsub(/[[:space:]]/, "", n)} n == "land-train" || n == "agy-cred-sync" || n == "grok-cred-sync" {r=$7; gsub(/[[:space:]]/, "", r); printf "%s=[%s]", n, r}' "$MAN21")"
if [[ "$roles23" == "land-train=[]agy-cred-sync=[]grok-cred-sync=[]" ]]; then
  pass "23d. land-train, agy-cred-sync and grok-cred-sync are rows of the real manifest, with no roles"
else
  fail "23d. real manifest rows (got=$roles23)"
fi

# 24. SPL-8471: a manifest row whose line is paused by hand
# (`#PAUSED-<who>-<when> <line>`, leading blanks allowed) is PAUSED, not MISSING.
P24="#PAUSED-ops-20270102" L24="* * * * * /bin/bash '/x/p.sh' # csi-spl:box-cron:paused-seats-free"
run24() { # run24 <own extra line> <desk line> [snippet after the source] -> out, rc; SEND_LOG
  rm -f "$SEND_LOG" "$STAMP_FILE"
  { cat "$TAB"; printf '%s\n' "$1"; } > "$T/tab24"; printf '%s\n' "$2" > "$T/desk24"
  # shellcheck source=/dev/null
  out=$(source "$FUNC_SH"; eval "${3:-}"; export CRON_HB_CRONTAB_FILE="$T/tab24" CRON_HB_DESK_CRONTAB_FILE="$T/desk24" CRON_HB_MANIFEST="${M24:-$MAN20}"
    DRY_RUN=0 do_cron_heartbeat_snitch 2>&1); rc=$?
}
paused24() { [[ $rc -eq 0 && "$(grep -c "^PAUSED    box-cron:paused-seats-free .*prefix=$1" <<<"$out")" == 1 \
  && "$out" == *"missing=0 paused=1"* && "$out" != *MISSING* && "$out" != *do_install_box_crons* && ! -e "$SEND_LOG" ]]; }
missing24() { [[ $rc -eq 1 && "$out" == *"MISSING   box-cron:$1 "* ]] && grep -q "box-cron:$1: in box-crons.manifest" "$SEND_LOG"; }
{ cat "$MAN20"; echo "other-row | * * * * * | src/o.sh | o.log |"; } > "$T/man24"
case24() { # case24 [snippet] -> the failed case ids
  local b="" sn="${1:-}"
  run24 "" "$P24 $L24" "$sn"; paused24 "$P24" || b+=" 24a"
  run24 "  $P24 $L24" "" "$sn"; paused24 "$P24" || b+=" 24b"
  run24 "$P24 $L24" "#PAUSED-old-1 $L24" "$sn"; paused24 "$P24,#PAUSED-old-1" || b+=" 24c"
  run24 "$P24 $L24" "$L24" "$sn"; { paused24 "$P24" && [[ "$out" == *"prefix=$P24 (an active line is there too: it counts)"* ]]; } || b+=" 24d"
  CRON_HB_MANIFEST_SKIP=paused-seats-free run24 "" "$P24 $L24" "$sn"; paused24 "$P24" || b+=" 24e"
  M24="$T/man24" run24 "" "$P24 $L24" "$sn"
  { missing24 other-row && [[ "$out" == *"missing=1 paused=1"* && "$out" != *"MISSING   box-cron:paused-seats-free"* ]] \
    && grep -q 'BOX_CRONS_ONLY=other-row ' "$SEND_LOG"; } || b+=" 24f"
  echo "$b"
}
bad=$(case24)
[[ -z "$bad" ]] && pass "24a..f. a paused row (desk, own, both, beside an active line, skipped, beside a missing row) is PAUSED, never MISSING" || fail "24.$bad"
bad=$(case24 '_chs_paused_rows() { :; }')
[[ "$bad" == " 24a 24b 24c 24d 24e 24f" ]] && pass "24g. RED CONTROL: without the pause rule 24a..f fail" || fail "24g. red control caught only:$bad"
bad=""
for l in "# $P24 $L24" "# a note on the job # csi-spl:box-cron:paused-seats-free" "$P24 $L24 (see the tag)"; do
  run24 "" "$l"; { missing24 paused-seats-free && [[ "$out" != *"PAUSED  "* ]]; } || bad+=" [$l]"
done
[[ -z "$bad" ]] && pass "24h. a comment that only mentions the tag or the prefix is still MISSING, with its alert" || fail "24h.$bad"

echo "=========================================="
echo "cron-heartbeat-snitch: $fails failure(s)"
echo "=========================================="
[[ "$fails" -eq 0 ]]
