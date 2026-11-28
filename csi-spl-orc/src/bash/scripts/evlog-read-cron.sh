#!/usr/bin/env bash
# evlog-read-cron.sh - do_spl_evlog_read DRY_RUN=0 once an hour, for each env
# of cnf env.box.evlog_reader.envs, from the desk user's crontab (spec 162
# section 10.4.3, row T7, SPL-5882): the box reader of the hub's Cloud Logging
# errors. Installed by do_install_box_crons as the row evlog-read of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:evlog-read`). A cron
# job reads no profile: the PATH is set here.
#
# The cnf decides: off unless env.box.evlog_reader.enabled, and only on a box
# env.box.evlog_reader.boxes lists (the box is SPOOL_BOX_TAG of box.env, else
# `hostname -s`); either way one SKIP line, exit 0. EVLOG_READER_CNF,
# EVLOG_BOX_NAME and EVLOG_CRON_RUN stand in for the cnf, the box and ./run in
# the test (spl-evlog-read.tst.sh).
#
# Exit: 0 every env read (or SKIP), 1 an env failed (the others still ran),
# 2 a refusal (no cnf, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
OA="$(basename "$ORC")"; OA="${OA%-orc}"
CNF="${EVLOG_READER_CNF:-$ORC/../$OA-cnf/$OA/all.env.yaml}"
[[ -r "$CNF" && -x "$ORC/run" ]] || { echo "FATAL no cnf at $CNF or no $ORC/run"; exit 2; }
on="$(yq -r '.env.box.evlog_reader.enabled // false' "$CNF")"
boxes=" $(yq -r '(.env.box.evlog_reader.boxes // []) | join(" ")' "$CNF") "
envs="$(yq -r '(.env.box.evlog_reader.envs // []) | join(" ")' "$CNF")"
me="${EVLOG_BOX_NAME:-$(sed -n 's/^SPOOL_BOX_TAG=//p' "${SPOOL_BOX_ENV:-/var/spool-hub/box.env}" 2>/dev/null | tail -n 1)}"
me="${me:-$(hostname -s)}"
[[ "$on" == true ]] || { echo "SKIP evlog-read is off (cnf env.box.evlog_reader.enabled: $on)"; exit 0; }
[[ "$boxes" == *" $me "* ]] || { echo "SKIP $me is not a reader box (cnf env.box.evlog_reader.boxes:$boxes)"; exit 0; }
cd "$ORC" || exit 2
rc=0
for env in $envs; do
  ENV="$env" DRY_RUN=0 timeout "${EVLOG_CRON_TIMEOUT_S:-900}" nice -n 10 "${EVLOG_CRON_RUN:-./run}" -a do_spl_evlog_read 2>&1 |
    sed "s/^/$env /" || rc=1
done
exit "$rc"
