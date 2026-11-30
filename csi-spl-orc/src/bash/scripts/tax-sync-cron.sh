#!/usr/bin/env bash
# tax-sync-cron.sh - do_spl_tax_sync DRY_RUN=0 once a week, for each env in
# TAX_SYNC_ENVS (default "dev prd", dev first), from the box user's crontab
# (spec 143 taxes-tab.md build slice S5, SPL-6899; owner HUM-10, csitea
# topic dc7c9c9a: "Weekly, after the weekly tax check"). The private tax
# project's weekly check runs on Tuesday 15:30 Europe/Helsinki; this row runs
# the night after it. Installed by do_install_box_crons as the row tax-sync
# of cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:tax-sync`). A
# cron job reads no profile: the PATH is set here.
#
# The index is <TAX_SYNC_DATA_DIR>/<year>/index.tsv, TAX_SYNC_DATA_DIR
# defaulting to the tax project's own default ($VERO_DATA_DIR, else
# $HOME/var/csi-tax/vero) and the year to the current one. A box without that
# index (every box but the main one) logs one SKIP line and exits 0. Nothing
# logged carries a row's value: the action prints counts and the snapshot id.
#
# Exit: 0 every env filed or SKIP, 1 an env failed (a failed dev stops prd:
# dev leads prd), 2 a refusal (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${TAX_SYNC_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }
cd "$ORC" || exit 2

data="${TAX_SYNC_DATA_DIR:-${VERO_DATA_DIR:-$HOME/var/csi-tax/vero}}"
year="${TAX_SYNC_YEAR:-$(date +%Y)}"
index="$data/$year/index.tsv"
[ -r "$index" ] || { say "SKIP no readable tax index for $year on this box"; exit 0; }

for env in ${TAX_SYNC_ENVS:-dev prd}; do
  out="$(env ENV="$env" TAX_INDEX_FILE="$index" DRY_RUN=0 timeout 300 nice -n 10 ./run -a do_spl_tax_sync 2>&1)"
  rc=$?
  while IFS= read -r line; do
    case "$line" in *OK*|*WARN*|*FATAL*) say "$env $line" ;; esac
  done <<<"$out"
  [ "$rc" = 0 ] || { say "WARN do_spl_tax_sync failed in $env (rc $rc); the envs after it were not run"; exit 1; }
done
exit 0
