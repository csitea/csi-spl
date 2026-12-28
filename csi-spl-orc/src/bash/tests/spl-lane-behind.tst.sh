#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_lane_behind and do_spl_lane_behind_install_cron (SPL-8224)
# on a throwaway root and a fixture crontab.
#   1. do_spl_lane_behind: DRY_RUN is checked; the dry run reports and never
#      sends, DRY_RUN=0 runs the scheduled prompts through --nudge
#   2. do_spl_lane_behind_install_cron only removes the older line now
#      (SPL-9915): the dry run prints the diff and changes nothing, DRY_RUN=0
#      drops that one line and keeps every other, a second run is a no-op,
#      install is refused and names the box cron row
# The report's own cases: features/spawn-agents/tests/test-lane-behind-report.sh.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

R="$T/spool"; mkdir -p "$R"; : >"$R/registry.tsv"
run() { SNIPPET='do_spl_lane_behind' IN_ORC_RUN=spl-lane-behind in_orc SPOOL_ROOT="$R" SPOOL_TEST=1 SPOOL_TMUX_SOCKET="$T/none.sock" "$@" 2>&1; }
out="$(run DRY_RUN=2)"; rc=$?
[ "$rc" -ne 0 ] && grep -q 'DRY_RUN must be 0 or 1' <<<"$out" && pass "1. DRY_RUN is checked" || fail "1. DRY_RUN=2 (rc $rc: $out)"
out="$(run)"; rc=$?
[ "$rc" -eq 0 ] && [ "$out" = "lanes=0 due=0 median_behind=0 max_behind=0" ] && pass "1. the dry run reports (no lanes)" || fail "1. dry run (rc $rc: $out)"
grep -q 'bash "$s" --nudge' "$PROJ_ROOT/src/bash/run/spl-lane-behind.func.sh" && [ "$(grep -c -- '--nudge' "$PROJ_ROOT/src/bash/run/spl-lane-behind.func.sh")" = 1 ] \
  && pass "1. only DRY_RUN=0 passes --nudge" || fail "1. --nudge wiring"
out="$(run DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && grep -q ' prompt=- asked=0 unread=0 failed=0 ' <<<"$out" && pass "1. DRY_RUN=0 runs the scheduled prompts" || fail "1. DRY_RUN=0 (rc $rc: $out)"

CT="$T/crontab"
printf '%s\n' '*/5 * * * * bash /x/a.sh # csi-spl:desk-reconcile-prd' '* * * * * bash /x/b.sh # csi-spl:lane-behind-other' '@reboot /usr/bin/true' >"$CT"
cp "$CT" "$T/crontab.orig"
printf '#!/bin/sh\nif [ "$1" = -l ]; then cat %q; else cp "$1" %q; fi\n' "$CT" "$CT" >"$T/fake-crontab"; chmod +x "$T/fake-crontab"
printf '%s\n' '*/5 * * * * bash /x/lane-behind-report.sh --nudge >> /x/l.log 2>&1 # csi-spl:lane-behind' >>"$CT"; cp "$CT" "$T/crontab.with"
rmv() { SNIPPET='do_spl_lane_behind_install_cron' IN_ORC_RUN=spl-lane-behind-install-cron in_orc SPOOL_ROOT="$R" LANE_BEHIND_CRONTAB="$T/fake-crontab" "$@" 2>&1; }
out="$(rmv)"
grep -q '^  -\*/5 .* # csi-spl:lane-behind$' <<<"$out" && cmp -s "$CT" "$T/crontab.with" && pass "2. the dry run prints the removal and changes nothing" || fail "2. dry run ($out)"
rmv DRY_RUN=0 >/dev/null
cmp -s "$CT" "$T/crontab.orig" && pass "2. DRY_RUN=0 drops that line, every other kept (the -other tag too)" || fail "2. remove ($(cat "$CT"))"
out="$(rmv DRY_RUN=0)"; rc=$?
[ "$rc" -eq 0 ] && grep -q 'OK cron: nothing to change' <<<"$out" && pass "2. a second run is a no-op" || fail "2. second run (rc $rc: $out)"
out="$(rmv DRY_RUN=0 LANE_BEHIND_CRON_ACTION=install)"; rc=$?
[ "$rc" -ne 0 ] && grep -q 'BOX_CRONS_ONLY=scheduled-prompts' <<<"$out" && cmp -s "$CT" "$T/crontab.orig" && pass "2. install is refused and names the box cron row" || fail "2. install (rc $rc: $out)"

echo "spl-lane-behind: ${fails} failure(s)"
[ "$fails" -eq 0 ]
