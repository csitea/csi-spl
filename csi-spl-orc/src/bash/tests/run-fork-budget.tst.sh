#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the fork cost every ./run pays before its action (SPL-7426, the
# every-minute crons' fork cost; owner HUM-10 2026-12-08: a box must not
# overreach its CPU band). Measured on a 16-core box: a bare ./run forked 66
# times (29 execs); each every-minute cron runs one or more. Counting shims for
# the commands the bootstrap used to fork (tee, sed, dirname, mkdir, date,
# hostname) sit first on PATH; the SECOND run of `./run` (warm: its dirs and
# its function index exist, as for a cron) of the orc, iac and utl trees may
# exec only:
#   1. sed at most twice (the one masking log tee per stream, do_run_log_tee);
#      no tee: before, tee + its >( ) + sed per stream
#   2. orc (the every-minute crons' ./run): no dirname, its eager func files
#      read ${BASH_SOURCE[0]%/*}; iac and utl print their count as INFO
#   3. no mkdir of a dir that is there, no date, no hostname (printf %()T,
#      $HOSTNAME)
#   4. control: the shims count (a `date` run under them is seen)
#   5. cron-no-stack.sh, which every frequent cron line starts in, runs a job
#      with no dirname, basename, date, mkdir or rm of its own (its lock dir
#      there, no stuck mark)
# RED on the tree before SPL-7426: tee 2, dirname 10, mkdir 3, date 1,
# hostname 1 per warm orc run; cron-no-stack.sh dirname 2, basename 1, date 1,
# mkdir 1, rm 1 per start.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
REPO="$(cd "$PROJ_ROOT/.." && pwd)"

shims="$T/shims"; mkdir -p "$shims"
for b in tee sed dirname basename mkdir rm date hostname; do
  real="$(command -v "$b")" || { fail "no $b on PATH"; continue; }
  printf '#!/bin/sh\necho %s >>"$FORK_SHIM_LOG"\nexec %s "$@"\n' "$b" "$real" >"$shims/$b"
  chmod +x "$shims/$b"
done

# count LOG NAME: the lines of LOG that are NAME
count() { local n=0 l; while IFS= read -r l; do [[ "$l" == "$2" ]] && n=$((n + 1)); done <"$1"; echo "$n"; }

# 4. control first: a shim that does not count makes every 0 below a lie
: >"$T/ctl.log"
FORK_SHIM_LOG="$T/ctl.log" PATH="$shims:$PATH" date >/dev/null
[[ "$(count "$T/ctl.log" date)" == 1 ]] && pass "4 control: a date run under the shims is counted" ||
  fail "4 control: the date shim counted nothing: the check is blind"

for m in csi-spl-orc csi-spl-iac csi-spl-utl; do
  h="$T/home-$m"; mkdir -p "$h" "$T/var-$m"
  run1() {
    (cd "$REPO/$m" && HOME="$h" VAR_DIR="$T/var-$m" FORK_SHIM_LOG="$1" PATH="$shims:$PATH" \
      ./run -a do_no_such_action_fork_budget </dev/null >/dev/null 2>&1)
  }
  : >"$T/$m.1.log"; run1 "$T/$m.1.log"
  : >"$T/$m.2.log"; run1 "$T/$m.2.log"
  L="$T/$m.2.log"
  s="$(count "$L" sed)"; t="$(count "$L" tee)"
  ((s <= 2 && t == 0)) && pass "1 $m: the log tee is one sed per stream ($s sed, $t tee)" ||
    fail "1 $m: $s sed and $t tee per ./run, want <= 2 sed and no tee"
  d="$(count "$L" dirname)"
  if [[ "$m" != csi-spl-orc ]]; then
    echo "INFO 2 $m: $d dirname per ./run (its own eager func files; no every-minute cron runs it)"
  elif [[ "$d" == 0 ]]; then pass "2 $m: no dirname in the bootstrap"
  else fail "2 $m: $d dirname per ./run, want 0 (read \${BASH_SOURCE[0]%/*})"
  fi
  k="$(count "$L" mkdir)"; a="$(count "$L" date)"; o="$(count "$L" hostname)"
  [[ "$k$a$o" == 000 ]] && pass "3 $m: no mkdir of an existing dir, no date, no hostname" ||
    fail "3 $m: $k mkdir, $a date, $o hostname per warm ./run, want 0 each"
done

# 5. the cron wrapper
mkdir -p "$T/locks"; printf '#!/bin/sh\nexit 0\n' >"$T/job.sh"; chmod +x "$T/job.sh"
cns() { FORK_SHIM_LOG="$1" PATH="$shims:$PATH" SPOOL_ROOT="$T/spool" CRON_NO_STACK_ALERT_SEND_BIN=none \
  bash "$PROJ_ROOT/src/bash/scripts/cron-no-stack.sh" "$T/locks/job.lock" /bin/bash "$T/job.sh" >/dev/null 2>&1; }
: >"$T/cns1.log"; cns "$T/cns1.log"; : >"$T/cns.log"; cns "$T/cns.log"
n=""; for b in dirname basename date mkdir rm; do c="$(count "$T/cns.log" "$b")"; [[ "$c" == 0 ]] || n+="$b=$c "; done
[[ -z "$n" ]] && pass "5 cron-no-stack.sh starts a job with no dirname, basename, date, mkdir or rm" ||
  fail "5 cron-no-stack.sh exec'd ${n% } per start, want none"

[[ $fails -eq 0 ]] && echo "PASS: all run-fork-budget.tst.sh assertions" || echo "FAIL: $fails run-fork-budget.tst.sh assertion(s)"
exit $((fails > 0))
