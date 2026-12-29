#!/usr/bin/env bash
# orch-inbox-archive-cron.sh - do_spl_orch_inbox with ORCH_INBOX_ARCHIVE=1 and
# ORCH_INBOX_CRON=1, hourly (spec 157 section 4.20, SPL-9997): the handled
# messages leave the orchestrator's inbox. The action holds the switch and the
# box rule. The box-crons row orch-inbox-archive; a cron job reads no profile.
# Exit: 0 ran, 1 the action failed (the next tick retries), 2 a refusal.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${ORCH_INBOX_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

cd "$ORC" || exit 2
out="$(env ORCH_INBOX_CRON=1 ORCH_INBOX_ARCHIVE=1 timeout 600 nice -n 10 ./run -a do_spl_orch_inbox 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in *orch-inbox:*|*"OK archived "*|*WARN*|*FATAL*) say "$line" ;; esac
done <<<"$out"
[ "$rc" = 0 ] || { say "WARN do_spl_orch_inbox rc=$rc"; exit 1; }
exit 0
