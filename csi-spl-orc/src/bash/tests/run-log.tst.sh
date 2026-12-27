#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a log directory nobody can write never aborts a ./run (SPL-2617,
# bug round 2 row 02). do_log resolves VAR_DIR/<org>/<app>/<proj>/dat/log/bash,
# then PROJ_PATH/dat/log/bash; when neither could be created, the append to
# the log file failed and the ERR trap turned the run FATAL (compact mode:
# "Command '[[ "${RUN_LOG_COMPACT:-0}" == "1" ]]' failed at line 430", full
# mode: "Command 'tee -a $log_file' failed at line 459"). Now do_log falls back
# to ${TMPDIR:-/tmp}/run-log-<uid>, else keeps no log file, warning on stderr.
#   1. both dirs blocked, compact and full: the action runs, exit 0, the line
#      lands in the TMPDIR fallback, a WARN on stderr
#   2. the fallback blocked too: still exit 0, no log file, WARN on stderr
#   3. an existing dat/log/bash, or today's log file in it, without write
#      permission (non-root only)
#   4. a slow stdout tee (SPL-2820): ./run returns only after its tee wrote
#      the last line, so `./run ... >f; grep f` never reads f too early
#   5. an action that ends in `exit` (a failure through error_handler, or its
#      own exit 0) does not idle in do_wait_tees (SPL-5192): with
#      RUN_TEE_WAIT_S=20 a counting `sleep` shim sees at most 100 polls (a
#      saved copy of the tee fd held it to the cap: ~1,000+ polls)
#   6. the day's log file takes its dir's group and stays group-writable
#      (bug round 15 row 03), so a second fleet user in that group appends to
#      it instead of falling back to TMPDIR; the group is a supplementary one
#      of the running user when it has one, read with stat
#   7. under TZ=Europe/Helsinki the line's stamp is UTC ISO 8601 Z, the day
#      file is the UTC day's and the tee logs' stamp is UTC (SPL-7987); the
#      fixed epoch is already the next day in Helsinki
#   8. define-all-run-vars.func.sh names LOG_FILE by the UTC day too
# Each case runs against the orc, iac and utl run.sh (kept in lockstep), in a
# throwaway tree with a probe action. A regular FILE in the way blocks a mkdir
# even for root, so cases 1-2 hold under any user.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)

# probe_tree <module> -- a throwaway <ns>-orc tree running <module>'s run.sh
probe_tree() {
  local d="$T/$1/csi-x/csi-x-orc"
  mkdir -p "$d/src/bash/run" "$d/lib/bash"
  cp "$APP_ROOT/$1/src/bash/run/run.sh" "$d/src/bash/run/run.sh"
  cp -r "$PROJ_ROOT/lib/bash/funcs" "$d/lib/bash/funcs"
  ln -s src/bash/run/run.sh "$d/run"
  cat >"$d/src/bash/run/log-probe.func.sh" <<'EOF'
do_log_probe() {
  do_log "INFO log probe line"
  echo "PROBE ran"
}
EOF
  echo "$d"
}

# run_probe <tree> <mode> <tmpdir> -- ./run the probe with both log dirs blocked
run_probe() {
  (cd "$1" && HOME="$T/home" VAR_DIR="$T/blocker/var" TMPDIR="$3" RUN_LOG="$2" \
    ./run -a do_log_probe </dev/null 2>"$T/err" >"$T/out")
}

mkdir -p "$T/home"
: >"$T/blocker"
for m in csi-spl-orc csi-spl-iac csi-spl-utl; do
  d="$(probe_tree "$m")"
  : >"$d/dat"
  for mode in compact full; do
    tmp="$T/tmp-$m-$mode"
    mkdir -p "$tmp"
    run_probe "$d" "$mode" "$tmp"
    rc=$?
    [[ $rc == 0 ]] && grep -q 'PROBE ran' "$T/out" && pass "$m $mode: blocked log dirs, the run exits 0" ||
      fail "$m $mode: blocked log dirs: rc=$rc $(grep -h FATAL "$T/out" "$T/err" | sed -n 1p)"
    grep -qs 'log probe line' "$tmp/run-log-$EUID/"*.log && pass "$m $mode: the line lands in the TMPDIR fallback" ||
      fail "$m $mode: no line in $tmp/run-log-$EUID: $(ls -R "$tmp" 2>&1 | sed -n 1,3p)"
    grep -q 'WARN.*not writable' "$T/err" && pass "$m $mode: a WARN on stderr names the fallback" ||
      fail "$m $mode: no WARN on stderr: $(head -2 "$T/err")"
  done

  run_probe "$d" compact "$T/blocker/tmp"
  rc=$?
  [[ $rc == 0 ]] && grep -q 'PROBE ran' "$T/out" && grep -q 'no log file' "$T/err" &&
    pass "$m: fallback blocked too, the run exits 0 with no log file" ||
    fail "$m: fallback blocked: rc=$rc $(grep -h 'FATAL\|WARN' "$T/out" "$T/err" | sed -n 1p)"
  rm -f "$d/dat"

  if [[ $EUID != 0 ]]; then
    mkdir -p "$d/dat/log/bash" && chmod 555 "$d/dat/log/bash"
    tmp="$T/tmp-$m-ro"
    mkdir -p "$tmp"
    run_probe "$d" full "$tmp"
    rc=$?
    chmod 755 "$d/dat/log/bash"
    [[ $rc == 0 ]] && grep -qs 'log probe line' "$tmp/run-log-$EUID/"*.log &&
      pass "$m: read-only dat/log/bash falls back to TMPDIR" ||
      fail "$m: read-only dat/log/bash: rc=$rc $(grep -h FATAL "$T/out" "$T/err" | sed -n 1p)"

    TZ=UTC printf -v day '%(%Y%m%d)T' -1
    : >"$d/dat/log/bash/csi-x-orc.$day.log" && chmod 444 "$d/dat/log/bash/csi-x-orc.$day.log"
    tmp="$T/tmp-$m-rofile"
    mkdir -p "$tmp"
    run_probe "$d" compact "$tmp"
    rc=$?
    [[ $rc == 0 ]] && grep -qs 'log probe line' "$tmp/run-log-$EUID/"*.log &&
      pass "$m: read-only log file falls back to TMPDIR" ||
      fail "$m: read-only log file: rc=$rc $(grep -h FATAL "$T/out" "$T/err" | sed -n 1p)"
  fi
done

# 4. a PATH shim delays the start of run.sh's own tees (not do_log's tee -a)
real_tee=$(command -v tee)
mkdir -p "$T/shim"
printf '#!/usr/bin/env bash\n[[ " $* " == *" -a "* ]] || sleep 0.3\nexec %q "$@"\n' "$real_tee" >"$T/shim/tee"
chmod +x "$T/shim/tee"
for m in csi-spl-orc csi-spl-iac csi-spl-utl; do
  (cd "$T/$m/csi-x/csi-x-orc" && PATH="$T/shim:$PATH" HOME="$T/home" VAR_DIR="$T/var-slow" TMPDIR="$T/tmp-slow" \
    ./run -a do_log_probe </dev/null 2>"$T/slow-$m.err" >"$T/slow-$m.out")
  rc=$?
  [[ $rc == 0 ]] && grep -q 'PROBE ran' "$T/slow-$m.out" && pass "$m: a slow stdout tee wrote before ./run returned" ||
    fail "$m: slow stdout tee: rc=$rc, stdout lost its last line: $(head -c 200 "$T/slow-$m.out")"
done

# 5. exit inside main_exec: the tees end at once, not at RUN_TEE_WAIT_S
real_sleep=$(command -v sleep)
mkdir -p "$T/count"
printf '#!/usr/bin/env bash\necho x >>%q\nexec %q "$@"\n' "$T/sleeps" "$real_sleep" >"$T/count/sleep"
chmod +x "$T/count/sleep"
for m in csi-spl-orc csi-spl-iac csi-spl-utl; do
  d="$T/$m/csi-x/csi-x-orc"
  printf 'do_fail_probe() {\n  echo "FAIL PROBE last line"\n  return 3\n}\n' >"$d/src/bash/run/fail-probe.func.sh"
  printf 'do_exit_probe() {\n  echo "EXIT PROBE last line"\n  exit 0\n}\n' >"$d/src/bash/run/exit-probe.func.sh"
  for c in fail:3 exit:0; do
    a=${c%%:*} want=${c#*:}
    : >"$T/sleeps"
    (cd "$d" && PATH="$T/count:$PATH" HOME="$T/home" VAR_DIR="$T/var-exit" TMPDIR="$T/tmp-exit" RUN_TEE_WAIT_S=20 \
      ./run -a "do_${a}_probe" </dev/null 2>"$T/exit-$m.err" >"$T/exit-$m.out")
    rc=$?
    n=$(wc -l <"$T/sleeps")
    [[ $rc == "$want" ]] && grep -qi "$a PROBE last line" "$T/exit-$m.out" && ((n <= 100)) &&
      pass "$m: do_${a}_probe exits $rc with its last line, $n tee poll(s)" ||
      fail "$m: do_${a}_probe: rc=$rc (want $want), $n tee poll(s) (max 100), out: $(tail -c 200 "$T/exit-$m.out")"
  done
done

# 6. the day's file takes its dir's group and stays group-writable (b15-03):
#    a supplementary group when the user has one, under umask 0022
grp=$(id -g)
for g in $(id -G); do [[ $g != "$(id -g)" ]] && grp=$g && break; done
for m in csi-spl-orc csi-spl-iac csi-spl-utl; do
  v="$T/var-grp-$m"
  mkdir -p "$v/csi/x/csi-x-orc/dat/log/bash" && chgrp "$grp" "$v/csi/x/csi-x-orc/dat/log/bash"
  (cd "$T/$m/csi-x/csi-x-orc" && umask 0022 && HOME="$T/home" VAR_DIR="$v" TMPDIR="$T/tmp-grp" ORG=csi APP=x \
    ./run -a do_log_probe </dev/null 2>"$T/grp-$m.err" >/dev/null)
  rc=$?
  TZ=UTC printf -v day '%(%Y%m%d)T' -1
  f="$v/csi/x/csi-x-orc/dat/log/bash/csi-x-orc.$day.log"
  got=$(stat -c '%g %A' "$f" 2>&1)
  [[ $rc == 0 && "$got" == "$grp -rw-rw-"* ]] && grep -q 'log probe line' "$f" &&
    pass "$m: the day's log file takes the dir's group $grp, group-writable" ||
    fail "$m: day file group/mode: rc=$rc, got '$got', want group $grp and g+w"
done

# 7. UTC stamps whatever the box zone: 2020-09-13T21:46:40Z is 2020-09-14 in Helsinki
epoch=1600033600
[[ "$(TZ=Europe/Helsinki date -d "@$epoch" +%Y%m%d)" == 20200914 ]] && pass "CONTROL: the local day differs from the UTC day" ||
  fail "CONTROL: no Europe/Helsinki zone data, cases 7 and 8 are blind"
for m in csi-spl-orc csi-spl-iac csi-spl-utl; do
  h="$T/home-utc-$m" v="$T/var-utc-$m"
  mkdir -p "$h"
  from=$(date -u +%Y%m%d_%H%M%S)
  (cd "$T/$m/csi-x/csi-x-orc" && TZ=Europe/Helsinki RUN_LOG_EPOCH="$epoch" HOME="$h" VAR_DIR="$v" TMPDIR="$T/tmp-utc" ORG=csi APP=x RUN_LOG=full \
    ./run -a do_log_probe </dev/null 2>"$T/utc-$m.err" >"$T/utc-$m.out")
  rc=$?
  to=$(date -u +%Y%m%d_%H%M%S)
  f="$v/csi/x/csi-x-orc/dat/log/bash/csi-x-orc.20200913.log"
  [[ $rc == 0 ]] && grep -qs ' 2020-09-13T21:46:40Z \[csi-x-orc\].*log probe line' "$f" && grep -q ' 2020-09-13T21:46:40Z \[.*log probe line' "$T/utc-$m.out" &&
    pass "$m: the line and the day file are UTC under TZ=Europe/Helsinki" ||
    fail "$m: UTC line and day file: rc=$rc, files: $(ls "${f%/*}" 2>&1), out: $(grep 'log probe line' "$T/utc-$m.out")"
  got=$(cd "$h/var/log/csi-x-orc" 2>/dev/null && ls -- *.out.log)
  st=${got%.out.log} st=${st##*.}
  [[ "$st" =~ ^[0-9]{8}_[0-9]{6}$ && ! "$st" < "$from" && ! "$st" > "$to" ]] &&
    pass "$m: the tee log's stamp is UTC under TZ=Europe/Helsinki" ||
    fail "$m: tee log stamp: got '$got', want $from..$to"
done

# 8. a date shim freezes the clock: -u decides the day in the name
real_date=$(command -v date)
mkdir -p "$T/clock"
printf '#!/usr/bin/env bash\nexec %q -d @%s "$@"\n' "$real_date" "$epoch" >"$T/clock/date"
chmod +x "$T/clock/date"
got=$(cd "$T/csi-spl-orc/csi-x/csi-x-orc" && PATH="$T/clock:$PATH" TZ=Europe/Helsinki bash -c \
  'source lib/bash/funcs/define-all-run-vars.func.sh && do_define_all_run_vars' 2>&1 | sed -n 's/^LOG_FILE=.*\///p')
[[ "$got" == csi-x-orc.20200913.log ]] && pass "define-all-run-vars: LOG_FILE is the UTC day's" ||
  fail "define-all-run-vars: LOG_FILE '$got', want csi-x-orc.20200913.log"

echo "run-log: $fails failure(s)"
(( fails == 0 ))
