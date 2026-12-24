#!/bin/bash
#------------------------------------------------------------------------------
# @description The weekly top 5 categories of the W findings of the R7 review
# @description verdicts, each with what enforces it today (spec 208 section
# @description 2.3, SPL-9254; owner HUM-10, e2b17b80 msg 878600e1 C: "Weekly
# @description top 5 W categories, each turned into a check or a brief rule").
# @description Read-only: it writes nothing, queues nothing, files nothing.
# @description It reads each message of SINCE..UNTIL in the inboxes, outboxes
# @description and archives of this box's spool root, retired agents included,
# @description once per msg_id. A verdict is a message that opens with a
# @description `review: <id> <vendor> PASS|FAIL <sha>` line; the same verdict
# @description sent again (reviewer, sha, result) counts once. Its open W<n>
# @description are the finding lines of a FAIL, else the read: part. Each goes
# @description to one category of csi-spl-cnf/csi-spl/w-categories.yaml; what
# @description matches none is listed as uncategorized, never guessed.
# @description It prints the counts, the boxes read, the top 5 (count, share,
# @description enforced, sample msg_ids) and, for each of them that nothing
# @description enforces, a ready-to-queue task text (TASK .. END TASK).
# @description The weekly do_report_delivery_throughput ends with it. The
# @description parser is spl-report-w-categories.py beside this file.
# @param SINCE (optional) - window start, YYYY-MM-DD[THH:MM[:SS]Z]; default UNTIL - 7 days
# @param UNTIL (optional) - window end, exclusive, same forms; default now
# @param W_CATEGORIES_FILE (optional) - the category table, default csi-spl-cnf/csi-spl/w-categories.yaml
# @param W_CATEGORIES_TOP (optional) - how many categories to print, default 5
# @param SPOOL_ROOT (optional) - default /var/spool-hub (its box.env names this box: SPOOL_BOX_TAG)
# @example ./run -a do_spl_report_w_categories
# @example SINCE=2026-12-14 UNTIL=2026-12-21 ./run -a do_spl_report_w_categories
#------------------------------------------------------------------------------
do_spl_report_w_categories() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" run_dir since until s_ep u_ep top="${W_CATEGORIES_TOP:-5}" cnf box
  do_require_bin python3 || return 1
  run_dir="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  declare -F spl_orch_load_ts >/dev/null || source "$run_dir/spl-orch-load-report.func.sh"
  until="$(spl_orch_load_ts "${UNTIL:-now}")" || return 1
  if [[ -n "${SINCE:-}" ]]; then since="$(spl_orch_load_ts "$SINCE")" || return 1
  else since="$(date -u -d "$until - 7 days" +%Y-%m-%dT%H:%M:%SZ)"; fi
  s_ep="$(date -u -d "$since" +%s)"; u_ep="$(date -u -d "$until" +%s)"
  (( s_ep < u_ep )) || { do_log "FATAL SINCE ($since) must be before UNTIL ($until)"; return 1; }
  [[ "$top" =~ ^[1-9][0-9]?$ ]] || { do_log "FATAL W_CATEGORIES_TOP must be 1..99, got: '$top'"; return 1; }
  [[ -d "$root" && -r "$root" ]] || { do_log "FATAL cannot read the spool root $root"; return 1; }
  cnf="${W_CATEGORIES_FILE:-$run_dir/../../../../csi-spl-cnf/csi-spl/w-categories.yaml}"
  [[ -r "$cnf" ]] || { do_log "FATAL cannot read the category table $cnf"; return 1; }
  box="$(sed -n 's/^SPOOL_BOX_TAG=\([A-Za-z0-9-]*\)$/\1/p' "$root/box.env" 2>/dev/null | tail -n1)"
  echo "W_CATEGORIES window=$since..$until"
  python3 "$run_dir/spl-report-w-categories.py" "$root" "$s_ep" "$u_ep" "$cnf" "$top" "${box:-this box (no SPOOL_BOX_TAG)}"
}
