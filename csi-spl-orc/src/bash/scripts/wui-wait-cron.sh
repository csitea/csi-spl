#!/usr/bin/env bash
# wui-wait-cron.sh - do_spl_wui_wait DRY_RUN=0 for prd: is the newest web UI
# release slower for people than the one before, over its limit, or suddenly
# bigger (spec 066 section 14, SPL-9763)? One #alerts note per slowdown until
# it is over; it never stops or rolls back a deploy. Read only on the hub.
# Installed by do_install_box_crons as the row wui-wait of
# cnf/box-crons/box-crons.manifest. A cron job reads no profile: the PATH is
# set here. WUI_WAIT_RUN stands in for ./run in the test.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH
ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
cd "$ORC" || exit 2
echo "$(date -u +%FT%TZ) START wui-wait"
rc=0
ENV=prd DRY_RUN=0 timeout "${WUI_WAIT_TIMEOUT_S:-600}" nice -n 10 "${WUI_WAIT_RUN:-./run}" -a do_spl_wui_wait 2>&1 || rc=$?
echo "$(date -u +%FT%TZ) STOP wui-wait rc=$rc"
[ "$rc" = 0 ] || exit 1
