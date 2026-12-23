#!/bin/bash
#------------------------------------------------------------------------------
# @description Set one issue's reviewer as the lease's seated desk: `spool
# @description issue update --ref ISSUE_REF --reviewer ISSUE_REVIEWER` (SPL-7202,
# @description spec 039 section Reviewer). The placer's R7 seat write runs it as
# @description the desk's owner when the lease's desk moved (spec 069 8.4): the
# @description placer cron runs as the box user, the desk is 0700 under the
# @description agent user, and every write said "no seated desk" (SPL-7251).
# @description The reviewer is a member of the workspace, HUM-<n> (SPL-9229), or
# @description an agent. By hand it replaces whoever is there; the placer's write
# @description passes ISSUE_REVIEWER_KEEP_MEMBER=1, which leaves a member in place.
# @description A dry run (the default) prints what it would do and calls no hub.
# @param ISSUE_REF (required) - the issue key, e.g. SPL-12
# @param ISSUE_REVIEWER (required) - the reviewer, a member HUM-<n> or an agent <ID>@<box>
# @param ISSUE_REVIEWER_KEEP_MEMBER (optional) - 1: an issue whose reviewer is a member keeps them; default 0
# @param DRY_RUN (optional) - 1 (default) or 0
# @param ENV TENANT_ID (optional) - default LEASE_ENV / LEASE_TENANT of <spool root>/dispatch/lease.conf
# @param DESK_AGENT (optional) - default the lease's first seated desk on this box
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ISSUE_REF=SPL-12 ISSUE_REVIEWER=c-281@box-b ./run -a do_spl_issue_reviewer_set
# @example ISSUE_REF=SPL-12 ISSUE_REVIEWER=c-281@box-b DRY_RUN=0 ./run -a do_spl_issue_reviewer_set
# @example ISSUE_REF=SPL-12 ISSUE_REVIEWER=HUM-10 DRY_RUN=0 ./run -a do_spl_issue_reviewer_set
#------------------------------------------------------------------------------
do_spl_issue_reviewer_set() {
  [[ "${ISSUE_REF:-}" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || { do_log "FATAL ISSUE_REF must be an issue key like SPL-12, got: '${ISSUE_REF:-}'"; return 1; }
  [[ -n "${ISSUE_REVIEWER:-}" ]] || { do_log "FATAL ISSUE_REVIEWER must name the reviewer of $ISSUE_REF, a member HUM-<n> or an agent <ID>@<box>"; return 1; }
  declare -F spl_spawn_reviewer_hub >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-placed.func.sh" || return 1
  if [[ "${DRY_RUN:-1}" != 0 ]]; then
    do_log "INFO DRY_RUN would set the reviewer of $ISSUE_REF to $ISSUE_REVIEWER as the lease's desk"
    return 0
  fi
  spl_spawn_reviewer_hub "$ISSUE_REF" "$ISSUE_REVIEWER" "${ISSUE_REVIEWER_KEEP_MEMBER:-0}"
}
