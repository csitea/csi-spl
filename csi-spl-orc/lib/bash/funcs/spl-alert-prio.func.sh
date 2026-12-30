#!/bin/bash
#------------------------------------------------------------------------------
# The priority of a new alert (SPL-10195, spec 175 section 3.5; owner HUM-10,
# t1 24c3cabe msg 2b138a4d): every automatic alert goes through do_spl_desk_post
# into the alarm channel (cnf env.ops_alarms.channel) and names its kind in
# DESK_ALERT_KIND; the kind's priority is cnf env.ops_alarms.priorities.<kind>.
# A DESK_* name, so it survives the hop to a moved desk.
#
# spl_alert_prio CHANNEL BODY_VAR ORIGIN_VAR
#   another channel            nothing changes
#   a kind with a row          ORIGIN_VAR = prio:N (`spool send --origin`,
#                              spec 150 3.3.3), unless the caller named an origin
#   a kind with no row         posted all the same: BODY_VAR ends with a visible
#                              mark, in brackets, so the alert tick's fingerprint
#                              (alert-issue-fold.py norm) stays the same
#   no DESK_ALERT_KIND         one WARN, the post as it was
# Never fails: an alert is never lost for its priority. Messages on stderr.
#------------------------------------------------------------------------------
spl_alert_prio() {
  local -n _ap_body="$2" _ap_origin="$3"
  local kind="${DESK_ALERT_KIND:-}" here cnf chan="" prio=""
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  cnf="${OPS_ALARM_CNF:-$here/../../../../csi-spl-cnf/csi-spl/all.env.yaml}"
  chan="$(yq -r '.env.ops_alarms.channel // ""' "$cnf" 2>/dev/null)"
  [[ "$1" == "${chan:-alerts}" ]] || return 0
  if [[ -z "$kind" ]]; then
    [[ -n "$_ap_origin" ]] || do_log "WARN a post into #$1 names no DESK_ALERT_KIND: it starts with no priority" >&2
    return 0
  fi
  [[ ! "$kind" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || prio="$(yq -r ".env.ops_alarms.priorities[\"$kind\"] // \"\"" "$cnf" 2>/dev/null)"
  if [[ "$prio" =~ ^[1-5]$ ]]; then
    [[ -n "$_ap_origin" ]] || _ap_origin="prio:$prio"
    return 0
  fi
  do_log "WARN alert kind '$kind' has no priority in env.ops_alarms.priorities: posted with the mark" >&2
  _ap_body+=$'\n\n'"(no priority set for the alert kind ${kind//[^A-Za-z0-9-]/?})"
}

# spl_alert_send ORIGIN CMD...: CMD, its two outputs as one. A spool binary from
# before SPL-10195 refuses --origin prio:N: the alert goes out without it.
spl_alert_send() {
  local origin="$1" out rc=0; shift
  out="$("$@" 2>&1)" || rc=$?
  if (( rc != 0 )) && [[ "$origin" == prio:* && "$out" == *"--origin must be"* ]]; then
    do_log "WARN this spool binary knows no --origin $origin: the alert is posted with no priority" >&2
    local a args=()
    while (( $# )); do
      a="$1"; shift
      if [[ "$a" == --origin && "${1:-}" == "$origin" ]]; then shift; else args+=("$a"); fi
    done
    rc=0; out="$("${args[@]}" 2>&1)" || rc=$?
  fi
  printf '%s\n' "$out"
  return "$rc"
}
