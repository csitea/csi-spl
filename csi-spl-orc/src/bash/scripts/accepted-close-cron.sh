#!/usr/bin/env bash
# accepted-close-cron.sh - do_spl_accepted_close DRY_RUN=0 every minute, on
# every box (spec 157 Rule 2, SPL-9987): the box of the dispatch lease holder
# sends the ACCEPTED of a landed lane, each box closes its own accepted seats.
# Installed by do_install_box_crons as the row accepted-close of
# cnf/box-crons/box-crons.manifest. A cron job reads no profile: PATH is set here.
#
# Switch: SPOOL_BOX_ACCEPTED_CLOSE=1|0 (env, else this box's box.env), else cnf
# env.box.accepted_close.enabled. Off: nothing runs and nothing is printed.
# The end posts of spec 206 R16, which the action also makes, go to people's
# discussions: off here (LANE_END_POST=0) until LANE_END_POST=1 is set.
#
# Exit: 0 ran or off, 1 the action failed (the next tick retries), 2 a refusal
# (worktree, no ./run, a missing or bad switch).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}:${HOME:-}/.local/bin"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${ACCEPT_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }
# shellcheck source=../../../lib/bash/funcs/spl-cloud-cnf.func.sh
source "$ORC/lib/bash/funcs/spl-cloud-cnf.func.sh" || { say "FATAL cannot read spl-cloud-cnf.func.sh"; exit 2; }

cnf="${ACCEPT_CNF:-$ORC/../csi-spl-cnf/csi-spl/all.env.yaml}"
on="$(spl_box_key SPOOL_BOX_ACCEPTED_CLOSE)"
[ -n "$on" ] || on="$(yq '.env.box.accepted_close.enabled' "$cnf" 2>/dev/null)"
case "$on" in
  1|true) ;;
  0|false) exit 0 ;;
  *) say "FATAL no switch: SPOOL_BOX_ACCEPTED_CLOSE or env.box.accepted_close.enabled of $cnf must be 1/true or 0/false, got '$on'"; exit 2 ;;
esac
wait_s="$(yq '.env.box.accepted_close.close_after_s' "$cnf" 2>/dev/null)"
[[ "$wait_s" =~ ^[1-9][0-9]*$ ]] || { say "FATAL env.box.accepted_close.close_after_s of $cnf must be seconds, got '$wait_s'"; exit 2; }

cd "$ORC" || exit 2
out="$(env ACCEPT_AUTHOR= ACCEPT_CLOSE_S="$wait_s" LANE_END_POST="${LANE_END_POST:-0}" DRY_RUN=0 timeout 900 nice -n 10 ./run -a do_spl_accepted_close 2>&1)"
rc=$?
grep -E 'FATAL|WARN|REFUSED|ACCEPTED|DEFER|OK (seat|first run)' <<<"$out" | while IFS= read -r line; do say "$line"; done
[ "$rc" = 0 ] || { say "WARN do_spl_accepted_close rc=$rc"; exit 1; }
