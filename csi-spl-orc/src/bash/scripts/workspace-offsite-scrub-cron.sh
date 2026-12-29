#!/usr/bin/env bash
# workspace-offsite-scrub-cron.sh - do_spl_workspace_offsite_scrub DRY_RUN=0
# once a day, for the envs of SCRUB_ENVS below: the files of a deleted
# workspace leave the off-site backup 30 days after the deletion (spec 203 row
# B10, SPL-9846). dev only, the owner's go of 2026-12-29 (msg 0ca3eea3); prd
# waits for a new go, asked after the first real erase on dev. The list is
# fixed here on purpose: no variable, argument or box.env changes it, adding
# prd is a reviewed commit to that line. A list that is empty or names
# anything else runs nothing. One env that fails does not stop the next. The
# row workspace-offsite-scrub of cnf/box-crons/box-crons.manifest, only for a
# box with the role offsite-scrub. The box needs the service account keys of
# the envs in the list and of the backup project. A cron job reads no profile:
# the PATH is set here. WOS_RUN stands in for ./run in the test.
# Exit: 0 every env done, 1 one failed or has versions left, 2 no checkout or
# the list is refused.
set -uo pipefail
SCRUB_ENVS=(dev)
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH
ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
cd "$ORC" || exit 2
((${#SCRUB_ENVS[@]})) || { echo "FATAL SCRUB_ENVS is empty: nothing runs"; exit 2; }
for e in "${SCRUB_ENVS[@]}"; do
  case "$e" in
    dev | prd) ;;
    *) echo "FATAL SCRUB_ENVS names '$e', not dev or prd: nothing runs"; exit 2 ;;
  esac
done
bad=0
for e in "${SCRUB_ENVS[@]}"; do
  echo "$(date -u +%FT%TZ) START workspace-offsite-scrub $e"
  rc=0
  ENV="$e" DRY_RUN=0 timeout "${WOS_TIMEOUT_S:-3600}" nice -n 10 "${WOS_RUN:-./run}" -a do_spl_workspace_offsite_scrub 2>&1 || rc=$?
  echo "$(date -u +%FT%TZ) STOP workspace-offsite-scrub $e rc=$rc"
  [ "$rc" = 0 ] || bad=1
done
exit "$bad"
