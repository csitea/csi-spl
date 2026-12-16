#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_lane_behind and do_spl_lane_behind_install_cron (SPL-8224)
# on a throwaway root and a fixture crontab.
#   1. do_spl_lane_behind: DRY_RUN is checked; the dry run reports and never
#      nudges, DRY_RUN=0 runs the report with --nudge
#   2. the install: the dry run prints the diff and changes nothing; DRY_RUN=0
#      adds ONE tagged line, every other line kept; a second install is a
#      no-op; a bad interval is refused; remove restores the crontab byte for
#      byte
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
[ "$rc" -eq 0 ] && grep -q '^lanes=0 ' <<<"$out" && pass "1. DRY_RUN=0 runs" || fail "1. DRY_RUN=0 (rc $rc: $out)"

CT="$T/crontab"
printf '%s\n' '*/5 * * * * bash /x/a.sh # csi-spl:desk-reconcile-prd' '* * * * * bash /x/b.sh # csi-spl:lane-behind-other' '@reboot /usr/bin/true' >"$CT"
cp "$CT" "$T/crontab.orig"
printf '#!/bin/sh\nif [ "$1" = -l ]; then cat %q; else cp "$1" %q; fi\n' "$CT" "$CT" >"$T/fake-crontab"; chmod +x "$T/fake-crontab"
inst() { SNIPPET='do_spl_lane_behind_install_cron' IN_ORC_RUN=spl-lane-behind-install-cron in_orc SPOOL_ROOT="$R" LANE_BEHIND_CRONTAB="$T/fake-crontab" LANE_BEHIND_ALLOW_WORKTREE=1 "$@" 2>&1; }
out="$(inst)"
grep -q '^  +\*/15 \* \* \* \* LANE_BEHIND_FETCH=1 bash .*lane-behind-report.sh --nudge >> '"$R"'/.lane-behind/lane-behind.log 2>&1 # csi-spl:lane-behind$' <<<"$out" \
  && pass "2. the dry run prints the line" || fail "2. dry-run diff ($out)"
cmp -s "$CT" "$T/crontab.orig" && pass "2. ...and changes nothing" || fail "2. the dry run wrote the crontab"
inst DRY_RUN=0 >/dev/null
[ "$(grep -c ' # csi-spl:lane-behind$' "$CT")" = 1 ] && pass "2. DRY_RUN=0 adds one tagged line" || fail "2. tagged lines: $(cat "$CT")"
cmp -s <(grep -v ' # csi-spl:lane-behind$' "$CT") "$T/crontab.orig" && pass "2. ...every other line kept (the -other tag too)" || fail "2. other lines changed"
out="$(inst DRY_RUN=0)"
grep -q 'OK cron: nothing to change' <<<"$out" && pass "2. a second install is a no-op" || fail "2. second install ($out)"
out="$(inst DRY_RUN=0 LANE_BEHIND_CRON_EVERY=60)"; rc=$?
[ "$rc" -ne 0 ] && grep -q 'must be 1..59' <<<"$out" && pass "2. a bad interval is refused" || fail "2. EVERY=60 (rc $rc: $out)"
inst DRY_RUN=0 LANE_BEHIND_CRON_ACTION=remove >/dev/null
cmp -s "$CT" "$T/crontab.orig" && pass "2. remove restores the crontab byte for byte" || fail "2. remove ($(cat "$CT"))"

echo "spl-lane-behind: ${fails} failure(s)"
[ "$fails" -eq 0 ]
