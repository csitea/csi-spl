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
# One UTC time for every box (SPL-9637): cron reads the box clock, so the row
# fires at 04:43..07:43 box time (a box at UTC+0..+3) and only the run in the
# UTC hour 04 of a Wednesday goes on. With a box-time row two boxes an hour
# apart would each file.
#
# Never on two boxes (SPL-9637): on a standby box (box.env BOX_CRONS_ROLES
# names finance-standby, or FINANCE_PRIMARY_BOX names another box) it runs only
# while that primary box is off, spl_box_primary_off
# (lib/bash/funcs/spl-box-standby.func.sh); in doubt it does not run.
#
# The index is <TAX_SYNC_DATA_DIR>/<year>/index.tsv, TAX_SYNC_DATA_DIR
# defaulting to the tax project's own default ($VERO_DATA_DIR, else
# $HOME/var/csi-tax/vero) and the year to the current one. A box without that
# index (every box but the main one) logs one SKIP line and exits 0. Nothing
# logged carries a row's value: the action prints counts and the snapshot id.
#
# Then (SPL-9637) the main box sends a changed index of this year, the one
# before or after, to the stand-in box: tax-index-send.sh, off unless box.env
# sets TAX_INDEX_PUSH_SSH; its lines start with "send"; it never changes the
# exit code below, and a standby box never sends.
#
# Env: TAX_SYNC_NOW (epoch s, tests), SPOOL_ROOT (default /var/spool-hub),
# SPOOL_BOX_ENV (default $SPOOL_ROOT/box.env).
#
# Exit: 0 every env filed or SKIP, 1 an env failed (a failed dev stops prd:
# dev leads prd), 2 a refusal (worktree, no ./run, no box tag, a standby box
# that names no other primary).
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

NOW="${TAX_SYNC_NOW:-$EPOCHSECONDS}"
[[ "$NOW" =~ ^[0-9]+$ ]] || { say "FATAL TAX_SYNC_NOW must be whole seconds"; exit 2; }
read -r dow hour < <(date -u -d "@$NOW" '+%u %H')
[ "$dow $hour" = "3 04" ] || { say "SKIP not Wednesday 04Z (UTC day $dow hour $hour)"; exit 0; }

# the standby rule: a box that cannot read it does not run
for lib in spl-cloud-cnf spl-box-standby; do
  # shellcheck disable=SC1090
  source "$ORC/lib/bash/funcs/$lib.func.sh" || { say "FATAL cannot read lib/bash/funcs/$lib.func.sh"; exit 2; }
done
root="${SPOOL_ROOT:-/var/spool-hub}"
export SPOOL_BOX_ENV="${SPOOL_BOX_ENV:-$root/box.env}"
roles="$(spl_box_key BOX_CRONS_ROLES)"
primary="$(spl_box_key FINANCE_PRIMARY_BOX)"
me="$(spl_box_key SPOOL_BOX_TAG)"
# no tag = no readable box.env: a standby box would pass for the primary
[ -n "$me" ] || { say "FATAL no SPOOL_BOX_TAG in $SPOOL_BOX_ENV: nothing run"; exit 2; }
standby=0
if [[ " ${roles//,/ } " == *" finance-standby "* ]] || [[ -n "$primary" && "$primary" != "$me" ]]; then
  standby=1
  [[ "$primary" =~ ^[a-z0-9][a-z0-9-]*$ && "$primary" != "$me" ]] ||
    { say "FATAL a standby box needs FINANCE_PRIMARY_BOX (another box) in box.env: nothing run"; exit 2; }
  why="$(spl_box_primary_off "$root/dispatch" "$primary" "$me" "$NOW")" || { say "SKIP standby: $why"; exit 0; }
  say "OK standby runs: $why"
fi

data="${TAX_SYNC_DATA_DIR:-${VERO_DATA_DIR:-$HOME/var/csi-tax/vero}}"
year="${TAX_SYNC_YEAR:-$(date -u +%Y)}"
index="$data/$year/index.tsv"
sync_rc=0
if [ -r "$index" ]; then
  for env in ${TAX_SYNC_ENVS:-dev prd}; do
    out="$(env ENV="$env" TAX_INDEX_FILE="$index" DRY_RUN=0 timeout 300 nice -n 10 ./run -a do_spl_tax_sync 2>&1)"
    rc=$?
    while IFS= read -r line; do
      case "$line" in *OK*|*WARN*|*FATAL*) say "$env $line" ;; esac
    done <<<"$out"
    [ "$rc" = 0 ] || { say "WARN do_spl_tax_sync failed in $env (rc $rc); the envs after it were not run"; sync_rc=1; break; }
  done
else
  say "SKIP no readable tax index for $year on this box"
fi

# SPL-9637: the main box sends a changed index to the stand-in box
# (tax-index-send.sh; off unless box.env sets TAX_INDEX_PUSH_SSH). After the
# sync, whatever it did; a failed send is its WARN line, tried again next
# week, and never changes this job's exit code. A standby box never sends.
# 780 s: more than its 3 years x 2 calls x 120 s (TAX_INDEX_SSH_TIMEOUT), so a
# slow year never cuts off the next one.
if [ "$standby" = 0 ]; then
  while IFS= read -r line; do say "send $line"; done < <(timeout 780 bash "$ORC/src/bash/scripts/tax-index-send.sh" "$data" 2>&1)
fi
exit "$sync_rc"
