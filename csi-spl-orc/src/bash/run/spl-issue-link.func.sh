#!/bin/bash
#------------------------------------------------------------------------------
# @description Link an issue to one more discussion, or unlink one, from a desk
# @description agent's pane: `spool issue link|unlink --as <agent> --ref <key>
# @description --discussion <topic>`. A create links its first discussions
# @description (do_spl_issue_create ISSUE_DISCUSSIONS); this adds or drops one
# @description later. The hub never unlinks an issue's last discussion. Prints
# @description one JSON line with the issue. A link to an issue that is diss
# @description or done logs one WARN with the command that reopens it, and
# @description changes nothing (SPL-7753). Dry run unless DRY_RUN=0.
# @param ENV (required) - dev or prd, or self (a self-hosted hub: do_spl_desk_cnf)
# @param TENANT_ID (required) - the tenant the desk is seated in
# @param DESK_AGENT (required) - the agent (the pane's id)
# @param ISSUE_REF (required) - the issue key, e.g. SPL-12
# @param ISSUE_DISCUSSION (required) - the topic uuid, or its /t/<uuid> link
# @param MODE (optional) - link (default) or unlink
# @param DESK_BOX (optional) - default box-desk
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TENANT_ID=t1 DESK_AGENT=CLE-00 ISSUE_REF=SPL-12 ISSUE_DISCUSSION=0f8fad5b-d9cb-469f-a165-70867728950e DRY_RUN=0 ./run -a do_spl_issue_link
# @example ENV=dev TENANT_ID=t1 DESK_AGENT=CLE-00 ISSUE_REF=SPL-12 ISSUE_DISCUSSION=/t/0f8fad5b-d9cb-469f-a165-70867728950e MODE=unlink DRY_RUN=0 ./run -a do_spl_issue_link
#------------------------------------------------------------------------------
do_spl_issue_link() {
  spl_issue_check_ref || return 1
  local mode="${MODE:-link}" d="${ISSUE_DISCUSSION:-}"
  local uuid='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
  [[ "$mode" == link || "$mode" == unlink ]] ||
    { do_log "FATAL MODE must be link or unlink, got: '$mode'"; return 1; }
  [[ "$d" =~ ^${uuid}$ || "$d" =~ ^([^[:space:]]*/)?t/${uuid}$ ]] ||
    { do_log "FATAL ISSUE_DISCUSSION must be a topic uuid or its /t/<uuid> link, got: '$d'"; return 1; }
  local out
  out="$(spl_desk_issue "$mode" --ref "$ISSUE_REF" --discussion "$d")" || { [[ -n "$out" ]] && printf '%s\n' "$out"; return 1; }
  printf '%s\n' "$out"
  [[ "${DRY_RUN:-1}" == 0 ]] || return 0
  do_log "OK ${DESK_AGENT} ${mode}ed $ISSUE_REF and $d"
  [[ "$mode" == link ]] && spl_issue_link_warn_closed "$out"
  return 0
}

# spl_issue_link_warn_closed <answer>: one WARN when the linked issue is diss
# or done. The owner's archive rule dismisses a topic's open issues, and a
# link to a live topic does not reopen them: SPL-7687 stayed diss unnoticed
# (2026-12-11), and the closer skips a diss key as already closed. It only
# warns: the issue may be closed on purpose.
spl_issue_link_warn_closed() {
  local st
  st="$(grep '^{' <<<"$1" | tail -n 1 | python3 -c 'import json, sys
try:
    d = json.load(sys.stdin)
except ValueError:
    d = {}
r = d.get("result") if isinstance(d, dict) else None
i = r.get("issue") if isinstance(r, dict) else None
print((i.get("status") if isinstance(i, dict) else "") or "")' 2>/dev/null)"
  [[ "$st" == diss || "$st" == "done" ]] || return 0
  do_log "WARN $ISSUE_REF is $st: the link does not reopen it. If the work goes on: ENV=${ENV:-} TENANT_ID=${TENANT_ID:-} DESK_AGENT=${DESK_AGENT:-} ISSUE_REF=$ISSUE_REF ISSUE_STATUS=wip DRY_RUN=0 ./run -a do_spl_issue_update"
}
