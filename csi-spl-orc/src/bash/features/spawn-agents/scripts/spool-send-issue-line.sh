#!/bin/bash
# spool-send-issue-line.sh FROM TO MSG_ID BODY KIND TASK - spec 206 F7 (R15,
# SPL-7816): spool-send.sh's issue-line hook, run as its own process and only
# for a kind task send. It sources spl-lane-instr-line.func.sh and calls
# spl_lane_instr_line_bg (cheap gate, then the detached comment), and always
# exits 0: a failed or hung comment never blocks or fails the send.
# A separate script, not an inline call in spool-send.sh, so a cron job that
# only sends notes (cpu-guard) holds no call path into the lane and desk code
# (install-box-crons.tst.sh case 7 measures those paths).
here="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null && pwd)" || exit 0
# shellcheck source=../../../run/spl-lane-instr-line.func.sh
. "$here/../../../run/spl-lane-instr-line.func.sh" 2>/dev/null || exit 0
spl_lane_instr_line_bg "$@" 2>/dev/null
exit 0
