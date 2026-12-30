#!/bin/bash
#------------------------------------------------------------------------------
# @description One #alerts note with the text on stdin (or ALERTS_NOTE_BODY),
# @description on the path the lease and the asks tick use (do_spl_desk_post,
# @description kind note, never a blocker), authored by the orch seat
# @description (lease.conf LEASE_ORCH; ALERTS_NOTE_AGENT overrides), in the
# @description lease tenant and env (spl_lane_init). Built for an iac action
# @description that alerts through a command line, e.g. the GCP VM auto-reset
# @description (SPL-8043: VM_RESET_ALERT_CMD of do_gcp_vm_reset_if_benched).
# @description No hub desk on this machine: the text is logged, not posted
# @description (exit 1). Dry run unless DRY_RUN=0 (prints the note).
# @param ALERTS_NOTE_BODY (optional) - the text, default stdin
# @param ALERTS_NOTE_AGENT (optional) - the author, default lease.conf LEASE_ORCH
# @param DESK_ALERT_KIND (optional) - the alert's kind (spec 175 3.5), read by do_spl_desk_post
# @param DRY_RUN (optional) - 1 (default) or 0
# @example echo "Box x: reset" | DRY_RUN=0 ./run -a do_spl_alerts_note
#------------------------------------------------------------------------------
do_spl_alerts_note() {
  local dry="${DRY_RUN:-1}" text="${ALERTS_NOTE_BODY:-}" who
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 2; }
  [[ -n "$text" ]] || text="$(cat)"
  [[ -n "${text//[[:space:]]/}" ]] || { do_log "FATAL no text: pass it on stdin or in ALERTS_NOTE_BODY"; return 2; }
  if [[ "$dry" == 1 ]]; then
    do_log "OK DRY_RUN would post in #alerts: $text"
    return 0
  fi
  spl_lane_init || return 1
  who="${ALERTS_NOTE_AGENT:-${LEASE_ORCH:-}}"
  if [[ "${LANE_MODE:-}" != hub || -n "${LANE_HUB_CMD:-}" || -z "$who" ]]; then
    do_log "ALERT (not posted: ${who:-no LEASE_ORCH}, mode ${LANE_MODE:-none}): $text"
    return 1
  fi
  ENV="$LANE_ENV" TENANT_ID="$LANE_TENANT" DESK_BOX="$LANE_DESK_BOX" DESK_AGENT="$who" DESK_CHANNEL=alerts \
    DESK_KIND=note DESK_BODY="$text" DRY_RUN=0 do_spl_desk_post >/dev/null 2>&1 ||
    { do_log "WARN the #alerts post failed: $text"; return 1; }
  do_log "ALERT posted in #alerts: $text"
}
