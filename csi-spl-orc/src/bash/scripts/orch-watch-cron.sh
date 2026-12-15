#!/usr/bin/env bash
# orch-watch-cron.sh - run <checkout>/bin/spl-orch-watch once (SPL-8046, spec
# 060 orch-watch.md): the manifest row orch-watch, every minute, on the boxes
# whose box.env BOX_CRONS_ROLES names orch-watch. The binary takes no argument
# and needs no agent session; it prints one JSON line. It is installed by
# do_build_spl_orch_watch.
#
# Exit: 0 a verdict, 1 no verdict, 2 usage, 3 no binary.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH
[ "$#" = 0 ] || { echo "orch-watch-cron: unknown argument: $1" >&2; exit 2; }
bin="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../.." && pwd)/bin/spl-orch-watch"
[ -x "$bin" ] || { printf '%s FATAL no %s: run do_build_spl_orch_watch\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$bin"; exit 3; }
exec "$bin"
