#!/bin/bash
#------------------------------------------------------------------------------
# @description Record one overruled W finding of an R7 review (spec 208 section
# @description 3.4, SPL-9255; owner HUM-10, efed6da3 msg ba999b9f D: "Count
# @description wrong W findings per reviewer vendor; above 15% the prompt is
# @description tightened"). Run it when the dispatch holder, the second reviewer
# @description of a pair or the owner rules that a W<n> was wrong. A W<n> the
# @description author fixed was right: never record it. The author of the change
# @description does not rule on it.
# @description It adds one row to $SPOOL_ROOT/dispatch/false-w.tsv, under flock:
# @description   ts msg_id ref vendor reviewer sha by reason
# @description A finding ruled on already (same message and W number) is kept as
# @description it is (rc 0, nothing added). It refuses (rc 1) a message this box
# @description does not hold, one that is no verdict, a W<n> that is not open in
# @description it and a vendor that is not the review's. The rate per vendor:
# @description do_spl_report_reviewer_false_w.
# @param FALSE_W_MSG (required) - the msg_id of the review message, a full uuid
# @param FALSE_W_REF (required) - the finding's number in it, W<n>
# @param FALSE_W_VENDOR (required) - the reviewer's vendor as its review line says it: claude, agy, grok, ..
# @param FALSE_W_REASON (required) - why the finding is wrong, one line
# @param FALSE_W_BY (required) - who ruled: <id>, <id>@<box> or HUM-<n>
# @param SPOOL_ROOT (optional) - the spool root, default /var/spool-hub
# @example FALSE_W_MSG=<uuid> FALSE_W_REF=W2 FALSE_W_VENDOR=grok FALSE_W_BY=c-002 FALSE_W_REASON="the line is not in the diff" ./run -a do_spl_review_false_w
#------------------------------------------------------------------------------
do_spl_review_false_w() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" msg="${FALSE_W_MSG:-}" ref="${FALSE_W_REF:-}" vendor="${FALSE_W_VENDOR:-}" by="${FALSE_W_BY:-}" reason
  do_require_bin python3 || return 1
  reason="$(tr -s '[:space:]' ' ' <<<"${FALSE_W_REASON:-}")"; reason="${reason# }"; reason="${reason% }"
  [[ "$msg" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { do_log "FATAL FALSE_W_MSG must be a full message uuid, got: '$msg'"; return 1; }
  [[ "$ref" =~ ^W[0-9]+$ ]] || { do_log "FATAL FALSE_W_REF must be W<n>, got: '$ref'"; return 1; }
  [[ "$vendor" =~ ^[a-z]+$ ]] || { do_log "FATAL FALSE_W_VENDOR must be a vendor name such as claude, got: '$vendor'"; return 1; }
  [[ "$by" =~ ^([a-z]-[0-9]{3}(@[A-Za-z0-9-]+)?|HUM-[0-9]+)$ ]] || { do_log "FATAL FALSE_W_BY must be <id>, <id>@<box> or HUM-<n>, got: '$by'"; return 1; }
  [[ -n "$reason" ]] || { do_log "FATAL FALSE_W_REASON must say why the finding is wrong"; return 1; }
  [[ -d "$root" && -r "$root" ]] || { do_log "FATAL cannot read the spool root $root"; return 1; }
  python3 "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-review-false-w.py" record "$root" "$msg" "$ref" "$vendor" "$by" "$reason"
}
