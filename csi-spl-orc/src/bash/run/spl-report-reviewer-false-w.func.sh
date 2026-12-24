#!/bin/bash
#------------------------------------------------------------------------------
# @description The share of wrong W findings per reviewer vendor (spec 208
# @description section 3.4, SPL-9255; owner HUM-10, efed6da3 msg ba999b9f D:
# @description "Count wrong W findings per reviewer vendor; above 15% the prompt
# @description is tightened"). Read-only: it changes no prompt, queues nothing
# @description and sends nothing.
# @description Of the R7 verdicts sent in SINCE..UNTIL it prints, per vendor, the
# @description W findings, how many of them were overruled (the rows that
# @description do_spl_review_false_w recorded) and the rate:
# @description   ALERT tighten-prompt  the rate is above 15%
# @description   OK                    it is 15% or less
# @description   too few to judge      under 10 findings: no rate
# @description For each ALERT it prints one ready-to-queue task text (TASK ..
# @description END TASK). A finding counts as wrong only by a recorded ruling; one
# @description the author fixed does not. The verdicts are read as
# @description do_spl_report_w_categories reads them (its parser is used): each
# @description msg_id and each verdict once, whatever box or folder holds it.
# @description rulings_outside counts the rulings on a finding that is not in this
# @description window or not on this box; they are in no rate. With no ruling recorded
# @description at all a NOTE says so: a rate of 0 then proves nothing.
# @param SINCE (optional) - window start, YYYY-MM-DD[THH:MM[:SS]Z]; default UNTIL - 14 days
# @param UNTIL (optional) - window end, exclusive, same forms; default now
# @param SPOOL_ROOT (optional) - the spool root, default /var/spool-hub
# @example ./run -a do_spl_report_reviewer_false_w
# @example SINCE=2026-12-01 UNTIL=2026-12-15 ./run -a do_spl_report_reviewer_false_w
#------------------------------------------------------------------------------
do_spl_report_reviewer_false_w() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" run_dir since until s_ep u_ep
  do_require_bin python3 || return 1
  run_dir="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  declare -F spl_orch_load_ts >/dev/null || source "$run_dir/spl-orch-load-report.func.sh"
  until="$(spl_orch_load_ts "${UNTIL:-now}")" || return 1
  if [[ -n "${SINCE:-}" ]]; then since="$(spl_orch_load_ts "$SINCE")" || return 1
  else since="$(date -u -d "$until - 14 days" +%Y-%m-%dT%H:%M:%SZ)"; fi
  s_ep="$(date -u -d "$since" +%s)"; u_ep="$(date -u -d "$until" +%s)"
  (( s_ep < u_ep )) || { do_log "FATAL SINCE ($since) must be before UNTIL ($until)"; return 1; }
  [[ -d "$root" && -r "$root" ]] || { do_log "FATAL cannot read the spool root $root"; return 1; }
  echo "REVIEWER_FALSE_W window=$since..$until"
  python3 "$run_dir/spl-review-false-w.py" report "$root" "$s_ep" "$u_ep"
}
