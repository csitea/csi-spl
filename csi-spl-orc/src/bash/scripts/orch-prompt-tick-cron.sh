#!/usr/bin/env bash
# orch-prompt-tick-cron.sh - do_spl_orch_prompt_tick DRY_RUN=0 from the box
# user's crontab, every 2 hours. TEMPORARY (SPL-7089): the lasting replacement
# is a spec 187 scheduled task that fires a prompt (SPL-2398). Every box runs
# it; only the box the fresh lease.orch names sends the prompt doc to the orch
# holder. Installed by do_install_box_crons as the row orch-prompt-tick of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:orch-prompt-tick`).
# A cron job reads no profile: the PATH is set here.
#
# Exit: 0 ran (sent, or nothing to do here), 1 the action failed (the next tick
# retries), 2 a refusal (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${ORCH_PROMPT_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

cd "$ORC" || exit 2
out="$(env DRY_RUN=0 timeout 300 nice -n 10 ./run -a do_spl_orch_prompt_tick 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in *orch-prompt-tick*|*WARN*|*FATAL*) say "$line" ;; esac
done <<<"$out"
[ "$rc" = 0 ] || { say "WARN do_spl_orch_prompt_tick rc=$rc"; exit 1; }
exit 0
