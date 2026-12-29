#!/usr/bin/env bash
# workspace-offsite-scrub-cron.sh - do_spl_workspace_offsite_scrub DRY_RUN=0
# once a day, dev then prd: the files of a deleted workspace leave the off-site
# backup 30 days after the deletion (spec 203 row B10, SPL-9846). One env that
# fails does not stop the other. The row workspace-offsite-scrub of
# cnf/box-crons/box-crons.manifest, only for a box with the role offsite-scrub:
# no box has it until the owner says go. The box needs the service account keys
# of both envs and of the backup project. A cron job reads no profile: the PATH
# is set here. WOS_RUN stands in for ./run in the test.
# Exit: 0 both envs done, 1 one failed or has versions left, 2 no checkout.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH
ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
cd "$ORC" || exit 2
bad=0
for e in dev prd; do
  echo "$(date -u +%FT%TZ) START workspace-offsite-scrub $e"
  rc=0
  ENV="$e" DRY_RUN=0 timeout "${WOS_TIMEOUT_S:-3600}" nice -n 10 "${WOS_RUN:-./run}" -a do_spl_workspace_offsite_scrub 2>&1 || rc=$?
  echo "$(date -u +%FT%TZ) STOP workspace-offsite-scrub $e rc=$rc"
  [ "$rc" = 0 ] || bad=1
done
exit "$bad"
