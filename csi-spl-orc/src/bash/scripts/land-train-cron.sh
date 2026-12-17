#!/usr/bin/env bash
# land-train-cron.sh - do_spl_land_train LAND_TRAIN_CMD=run DRY_RUN=0 from the
# box user's crontab, every minute (spec 206 F3 = SPL-7813, the train's
# schedule). The action decides the rest: it runs only on the box of the fresh
# dispatch lease holder (elsewhere one SKIP, nothing touched), a train leaves
# only by its leave rule (2+ queued entries, or the oldest waited cnf
# env.land_train.wait_s), and one train at a time (its own flock). Installed
# by do_install_box_crons as the row land-train of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:land-train`). A cron
# job reads no profile: the PATH is set here.
#
# A train gates (and, on a red, bisects and gates again) for longer than
# cron-no-stack.sh's 1800 s stuck age, so the job declares its own max: the
# timeout (LAND_TRAIN_CRON_TIMEOUT_S, default 7200) + 600.
#
# Off switch, no crontab edit: LAND_TRAIN_CRON=0 in the dispatch lease.conf.
# Idle ticks (not the holder's box, an empty queue, a train still waiting,
# another train running) print nothing.
#
# Exit: 0 ran (a train, or nothing to do here), 1 the action failed (the next
# tick retries), 2 a refusal (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${LAND_TRAIN_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

on="$(sed -n 's/^LAND_TRAIN_CRON=\([01]\)$/\1/p' "${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf" 2>/dev/null | tail -1)"
[ "${on:-1}" = 0 ] && exit 0

tmo="${LAND_TRAIN_CRON_TIMEOUT_S:-7200}"
[[ "$tmo" =~ ^[1-9][0-9]{0,4}$ ]] || { say "FATAL LAND_TRAIN_CRON_TIMEOUT_S must be 1..99999 s, got '$tmo'"; exit 2; }
lib="$ORC/lib/bash/funcs/spl-desk-cron-lock.func.sh"
# shellcheck source=../../../lib/bash/funcs/spl-desk-cron-lock.func.sh
[ -r "$lib" ] && source "$lib" && spl_cron_no_stack_declare_max $(( tmo + 600 ))

cd "$ORC" || exit 2
out="$(env LAND_TRAIN_CMD=run DRY_RUN=0 timeout "$tmo" nice -n 10 ./run -a do_spl_land_train 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in
    ''|*'SKIP LAND-TRAIN'*|'land queue: empty'|*'land train: no queued entry'*|*'land train: waits,'*) ;;
    *) say "$line" ;;
  esac
done <<<"$out"
[ "$rc" = 0 ] || { say "WARN do_spl_land_train rc=$rc"; exit 1; }
exit 0
