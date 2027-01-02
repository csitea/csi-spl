#!/bin/bash
#------------------------------------------------------------------------------
# @description One issue's status on the hub, read-only: `spool issue get` as
# @description the lease's seated desk (the same desk do_spl_lane_issue files
# @description with). The /exit-clean issue gate (li_gate, spawn-agents/lib/
# @description lane-issue.inc.sh) asks it when a lane landed no commit: an
# @description issue the orchestrator already set done on the hub lets the
# @description lane exit (SPL-1813). Prints one line `issue-status<TAB><key>
# @description <TAB><status>`, and for an archived issue (SPL-2607) a 4th
# @description field: `auto-closed` when the hub's SPL-1729 epic close archived
# @description it, else `archived` (SPL-2558: the placer reopens only the
# @description first), then a 5th, the archive's time (archived_at, SPL-9613), when
# @description the hub answers one; exit 1 when the hub read fails or has no status.
# @description A read, so it calls the hub without DRY_RUN=0.
# @description With ISSUE_STATUS_TOPIC=1 a 2nd line `issue-topic<TAB><key><TAB>
# @description <uuid>` names the issue's own discussion (its task_id in
# @description #issues), when the answer has one (SPL-9013: the lane row of a
# @description restored lane falls back to it when the hub refuses its topic).
# @description With ISSUE_STATUS_LINKS=1 a line `issue-links<TAB><key><TAB><n>`
# @description counts the discussions the answer carries (0: not read, an issue
# @description has one at least), then one `issue-link<TAB><key><TAB><uuid><TAB>
# @description <state>` (live, archived or gone) per linked topic, the
# @description workspace's issue backlog left out (SPL-8069: an archived topic
# @description frees no lane whose issue now lives in a live discussion).
# @param ISSUE_REF (required) - the issue key, e.g. SPL-12
# @param ISSUE_STATUS_TOPIC (optional) - 1 adds the issue-topic line
# @param ISSUE_STATUS_LINKS (optional) - 1 adds the issue-links and issue-link lines
# @param ISSUE_STATUS_MORE (optional) - more keys, blank separated: the same lines for each (SPL-10428), none for a key with no status; the exit code is ISSUE_REF's
# @param ENV TENANT_ID (optional) - default LEASE_ENV / LEASE_TENANT of <spool root>/dispatch/lease.conf
# @param DESK_AGENT (optional) - default the lease's first seated desk on this box
# @param DESK_BOX (optional) - default this box's desk box
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @example ISSUE_REF=SPL-12 ./run -a do_spl_issue_status
#------------------------------------------------------------------------------
do_spl_issue_status() {
  do_require_bin jq || return 1
  spl_issue_check_ref || return 1
  local key rc=0
  spl_lane_issue_desk "${SPOOL_ROOT:-/var/spool-hub}" 0 || return 1
  # once here: spl_desk_issue_run runs in $(...), where its own "once" is lost,
  # so each key would load the whole cnf again (1.3 CPU-s a key, SPL-10428)
  [[ -z "${ISSUE_STATUS_MORE:-}" ]] || spl_desk_issue_once >&2 || return 1
  spl_issue_status_one || rc=1
  for key in ${ISSUE_STATUS_MORE:-}; do
    ISSUE_REF="$key"
    spl_issue_check_ref && spl_issue_status_one
  done
  return $rc
}

# The lines of ISSUE_REF, read as the desk do_spl_issue_status set.
spl_issue_status_one() {
  local out st arch
  out="$(spl_desk_issue_run get --ref "$ISSUE_REF")" || return 1
  st="$(tail -n 1 <<<"$out" | jq -r '(.result.issue.status // .result.status // "")' 2>/dev/null)"
  [[ "$st" =~ ^[a-z_]+$ ]] || { do_log "FATAL no status for $ISSUE_REF in the hub answer"; return 1; }
  arch="$(tail -n 1 <<<"$out" | jq -r '(.result.issue // .result) as $i | if ($i.archived // false) != true then "" elif $i.auto_closed == true then "\tauto-closed" else "\tarchived" end
    | if . != "" and ($i.archived_at // "") != "" then . + "\t" + $i.archived_at else . end' 2>/dev/null)"
  printf 'issue-status\t%s\t%s%s\n' "$ISSUE_REF" "$st" "$arch"
  local t
  if [[ "${ISSUE_STATUS_TOPIC:-}" == 1 ]]; then
    t="$(tail -n 1 <<<"$out" | jq -r '(.result.issue // .result).task_id // ""' 2>/dev/null)"
    [[ "$t" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] && printf 'issue-topic\t%s\t%s\n' "$ISSUE_REF" "$t"
  fi
  [[ "${ISSUE_STATUS_LINKS:-}" == 1 ]] || return 0
  t="$(TENANT_ID="${TENANT_ID:-}" spl_lane_issue_default_topic)"
  tail -n 1 <<<"$out" | jq -r --arg k "$ISSUE_REF" --arg d "$t" '(.result.issue // .result).discussions // [] | "issue-links\t\($k)\t\(length)",
    (.[] | select((.task_id // "") != "" and .task_id != $d) | "issue-link\t\($k)\t\(.task_id)\t\(.state // "")")' 2>/dev/null
  return 0
}
