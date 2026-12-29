#!/usr/bin/env bash
# asks-auto-close-cron.sh - do_spl_asks_auto_close every 5 min (SPL-9996, spec
# 157 row B9), the row asks-auto-close of cnf/box-crons/box-crons.manifest. Off
# until cnf env.box.asks_auto_close.enabled. Exit: 0 ran or off, 1 the action
# failed (the next tick retries), 2 a refusal (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH
say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
[[ "$ORC" != *-wt/* ]] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; }
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }
cd "$ORC" || exit 2
out="$(env ENV="${ENV:-prd}" DRY_RUN=0 timeout 240 nice -n 10 ./run -a do_spl_asks_auto_close 2>&1)"
rc=$?
grep -E 'asks-auto-close|ask [0-9a-f]{8}|WARN|FATAL' <<<"$out" | while IFS= read -r line; do say "$line"; done
[ "$rc" = 0 ] || { say "WARN do_spl_asks_auto_close rc=$rc"; exit 1; }
