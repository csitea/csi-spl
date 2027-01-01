#!/usr/bin/env bash
# vendor-terms-check-cron.sh - do_spl_vendor_terms_check DRY_RUN=0 once a month
# from the box user's crontab (spec 159 row T9, SPL-4097: monthly vendor terms watch).
# Fetches the nine URLs of spec 159 section 4.1, compares the quoted sentences,
# and opens an issue when one changes or goes missing. Installed by
# do_install_box_crons as the row vendor-terms-check of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:vendor-terms-check`).
#
# Never on two boxes (SPL-9636): two boxes that list the open issues before
# either files would open one twice. A standby box runs it only while its
# primary is off, the rule of tax-sync-cron.sh (spl_box_standby_gate,
# lib/bash/funcs/spl-box-standby.func.sh).
#
# Env: VENDOR_TERMS_ENV (default prd: the issues live there, and the action's
# own default, dev, refused every issue, SPL-10358), VENDOR_TERMS_NOW (tests).
#
# Exit: 0 checked and clean, issue filed or SKIP, 1 check or filing failed, 2 refusal
# (worktree, no ./run, a standby box with no box tag or no other primary).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s
' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${VENDOR_TERMS_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }
cd "$ORC" || exit 2

# the standby rule: a box that cannot read it does not run
for lib in spl-cloud-cnf spl-box-standby; do
  # shellcheck disable=SC1090
  source "$ORC/lib/bash/funcs/$lib.func.sh" || { say "FATAL cannot read lib/bash/funcs/$lib.func.sh"; exit 2; }
done
root="${SPOOL_ROOT:-/var/spool-hub}"
export SPOOL_BOX_ENV="${SPOOL_BOX_ENV:-$root/box.env}"
spl_box_standby_gate "$root" "${VENDOR_TERMS_NOW:-$EPOCHSECONDS}"; gate=$?
case "$gate" in
  0) [ "$SPL_STANDBY" = 1 ] && say "$SPL_STANDBY_LINE" ;;
  3) say "$SPL_STANDBY_LINE"; exit 0 ;;
  *) say "$SPL_STANDBY_LINE"; exit 2 ;;
esac

out="$(env ENV="${VENDOR_TERMS_ENV:-prd}" DRY_RUN=0 timeout 300 nice -n 10 ./run -a do_spl_vendor_terms_check 2>&1)"
rc=$?
while IFS= read -r line; do
  case "$line" in *'vendor terms'*|*OK*|*WARN*|*FATAL*|*PLAN*|*ISSUE*|*ALERT*) say "$line" ;; esac
done <<<"$out"
exit "$rc"
