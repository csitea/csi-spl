#!/usr/bin/env bash
# grok-cred-sync-cron.sh - keep a grok replica login in step with the one box
# that renews it (SPL-7971): do_spl_agent_cred_sync CRED_VENDOR=grok, whose
# cnf row (env.box.agent_cred_sync.grok, replica: true) takes the renewal
# token out on the source box, so only that box ever renews. Two forms, from
# this box's box.env ("<tag>=<ssh dest>"):
#   SPOOL_GROK_LOGIN_PEERS=<tag>=<dest>,...  on the renewing box: this box ->
#                                            each peer (a push)
#   SPOOL_GROK_LOGIN_SOURCE=<tag>=<dest>     on a replica box: the source ->
#                                            this box (a pull, for a box the
#                                            source cannot reach over ssh)
# Neither set (every other box): the tick runs nothing and logs nothing.
# SPOOL_LOGIN_PEERS (claude's and agy's refresher list) is not read: grok's
# renewing box is its own. Installed by do_install_box_crons as the row
# grok-cred-sync of cnf/box-crons/box-crons.manifest
# (`# csi-spl:box-cron:grok-cred-sync`). The action's guards hold: newer
# only, temp + mv 600 with a .bak-cred, the `grok -p` proof on the target, a
# roll back when it fails, and never over a target's own sign-in. It never
# runs `grok login` or `grok logout`. A cron job reads no profile: the PATH
# is set here. GROK_SYNC_CRON_DRY_RUN=1 makes the tick a plan only. Test
# seam: GROK_SYNC_RUN_CMD, the command run in place of
# `./run -a do_spl_agent_cred_sync` (it sees the CRED_* env).
#
# Exit: 0 done or nothing to do, 1 a sync failed or was refused, 2 setup.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${GROK_SYNC_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
BOX_ENV="${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}"
benv() { sed -n "s/^$1=//p" "$BOX_ENV" 2>/dev/null | tail -1 | tr -d "\"'"; }
here="$(benv SPOOL_BOX_TAG | tr -d ' ')"
peers="$(benv SPOOL_GROK_LOGIN_PEERS)"
src="$(benv SPOOL_GROK_LOGIN_SOURCE)"
[ -n "$peers$src" ] || exit 0
[ -n "$here" ] || { say "FATAL no SPOOL_BOX_TAG in $BOX_ENV"; exit 2; }

# sync <from tag> <to tag> <the peer's tag=dest>
sync() {
  # shellcheck disable=SC2086  # GROK_SYNC_RUN_CMD is a command line
  ( cd "$ORC" && env SPOOL_ROOT="$SPOOL_ROOT" CRED_VENDOR=grok CRED_SRC_BOX="$1" CRED_DST_BOX="$2" CRED_PEERS="$3" \
      DRY_RUN="${GROK_SYNC_CRON_DRY_RUN:-0}" timeout 300 ${GROK_SYNC_RUN_CMD:-./run -a do_spl_agent_cred_sync} 2>&1 ) |
    grep -E '^(cred-sync|FATAL)' | sed "s/^/$(date -u +%Y-%m-%dT%H:%M:%SZ) /"
  return "${PIPESTATUS[0]}"
}

rc=0
for p in ${peers//,/ }; do
  sync "$here" "${p%%=*}" "$p" || rc=1
done
if [ -n "$src" ]; then
  sync "${src%%=*}" "$here" "$src" || rc=1
fi
exit "$rc"
