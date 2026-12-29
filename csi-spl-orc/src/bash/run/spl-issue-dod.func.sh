#!/bin/bash
#------------------------------------------------------------------------------
# @description Writes the Definition of Done evidence on an issue (SPL-8208,
# @description owner HUM-10 t1 457d4cd2): its six dod_* fields, each set from
# @description its DOD_* var. The description is not written: an old
# @description `Definition of Done:` block in it stays as it is (SPL-9355,
# @description P2-05f). The hub refuses a move to done while a line has no
# @description evidence (409 dod_incomplete). DOD_CLOSE=1 then moves the
# @description issue to done; a line still pending prints it and exits 3, the
# @description issue stays open. The lane runs it in its landed result: the
# @description closer (do_spl_issue_close_landed) writes the Traceability line
# @description when the citing commit lands. The doc:
# @description csi-spl-doc/doc/md/issue-definition-of-done.md. The block
# @description parse: scripts/issue-dod.py. What has evidence is read from the
# @description issue's dod_* fields (SPL-9355, spec 135 section 14.4), from the
# @description block only when no field is set. A line that does not apply says
# @description why, `n/a (docs-only push, no deploy)`; a bare n/a is no evidence.
# @param ISSUE_REF (required) - the issue key, e.g. SPL-12
# @param DOD_AC (optional) - AC verified: the test output, screenshot or log that proves each acceptance criterion
# @param DOD_REVIEW (optional) - Review passed: the R7 verdict line (reviewer, PASS, msg id)
# @param DOD_GO (optional) - GO given: the GO message id (the dispatch holder's or the owner's) after the review PASS
# @param DOD_CHECKS (optional) - Checks green: the CI run links of the sha
# @param DOD_TRACE (optional) - Traceability complete: the sha that cites the key and landed (the closer writes it)
# @param DOD_DEPLOY (optional) - Deployed: sha on master, dev and prd deploy lag, docs path
# @param DOD_DEPLOY_SHA (optional) - the landed sha: do_check_deploy_lag (GRACE_MINUTES=0) must read every component `current` on dev AND prd, then the Deployed line says so (+ DOD_DEPLOY, e.g. the docs path); not served: rc 3, the line not written
# @param DOD_CLOSE (optional) - 1: move the issue to done once every line has evidence; default 0
# @param ENV TENANT_ID (optional) - default LEASE_ENV / LEASE_TENANT of <spool root>/dispatch/lease.conf
# @param DESK_AGENT (optional) - default the lease's first seated desk on this box
# @param DESK_BOX (optional) - default this box's desk box
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) prints the six values as they would be, writes nothing; 0 writes
# @example ISSUE_REF=SPL-12 DOD_REVIEW='R7 PASS g-123 msg 1a2b3c4d' DOD_CHECKS='<ci run url>' DOD_CLOSE=1 DRY_RUN=0 ./run -a do_spl_issue_dod
#------------------------------------------------------------------------------
do_spl_issue_dod() {
  do_require_bin jq python3 || return 1
  spl_issue_check_ref || return 1
  local -a sets=()
  spl_issue_dod_sets sets
  if [[ -n "${DOD_DEPLOY_SHA:-}" ]]; then
    spl_issue_dod_served "$DOD_DEPLOY_SHA" || return
    sets+=("deploy=${DOD_DEPLOY_SHA:0:12} served on dev and prd (do_check_deploy_lag: current)${DOD_DEPLOY:+; $DOD_DEPLOY}")
  fi
  [[ ${#sets[@]} -gt 0 || "${DOD_CLOSE:-0}" == 1 ]] ||
    { do_log "FATAL set at least one of DOD_AC DOD_REVIEW DOD_GO DOD_CHECKS DOD_TRACE DOD_DEPLOY DOD_DEPLOY_SHA, or DOD_CLOSE=1"; return 1; }
  local dry=1
  [[ "${DRY_RUN:-1}" == 0 ]] && dry=0
  spl_lane_issue_desk "${SPOOL_ROOT:-/var/spool-hub}" 0 || return 1
  if (( dry )); then
    local vals rc=0
    vals="$(mktemp)"
    spl_issue_dod_values "$ISSUE_REF" "$vals" &&
      python3 "$PROJ_PATH/src/bash/scripts/issue-dod.py" fill "$vals" "${sets[@]}" || rc=1
    rm -f "$vals"
    (( rc )) || do_log "INFO dry run: nothing written on $ISSUE_REF (DRY_RUN=0 writes)"
    return $rc
  fi
  if (( ${#sets[@]} )); then
    local p; local -a up=()
    for p in "${sets[@]}"; do up+=("--dod-${p%%=*}" "${p#*=}"); done
    spl_desk_issue_run update --ref "$ISSUE_REF" "${up[@]}" >/dev/null || return 1
    do_log "OK the Definition of Done of $ISSUE_REF written"
  fi
  [[ "${DOD_CLOSE:-0}" != 1 ]] || spl_issue_dod_close "$ISSUE_REF"
}

# spl_issue_dod_sets ARRAY: NAME=EVIDENCE for each set DOD_* var. A blank one
# is not set: it would clear the field. DOD_DEPLOY_SHA makes its own deploy.
spl_issue_dod_sets() {
  local -n _out="$1"
  local pair v
  for pair in DOD_AC=ac DOD_REVIEW=review DOD_GO=go DOD_CHECKS=checks DOD_TRACE=trace DOD_DEPLOY=deploy; do
    v="${pair%%=*}"; v="${!v:-}"
    [[ "$pair" == *=deploy && -n "${DOD_DEPLOY_SHA:-}" ]] && continue
    [[ "$v" == *[![:space:]]* ]] && _out+=("${pair#*=}=$v")
  done
  return 0
}

# spl_issue_dod_served SHA: 0 when dev AND prd serve SHA (every component of
# do_check_deploy_lag reads `current`, no grace); else 3 and the verdicts.
spl_issue_dod_served() {
  [[ "$1" =~ ^[0-9a-f]{7,40}$ ]] || { do_log "FATAL DOD_DEPLOY_SHA must be a commit sha: '$1'"; return 1; }
  declare -F do_check_deploy_lag >/dev/null || source "$PROJ_PATH/src/bash/run/check-deploy-lag.func.sh"
  local e out ln rx ok_rx nb seen bad=""
  for e in dev prd; do
    out="$(ENV="$e" SHA="$1" GRACE_MINUTES=0 do_check_deploy_lag 2>&1)"
    rx="^$e (hub|wui) " ok_rx="^$e (hub|wui) current( |$)" nb="" seen=0
    while IFS= read -r ln; do
      [[ "$ln" =~ $rx ]] || continue
      seen=1
      [[ "$ln" =~ $ok_rx ]] || nb+="${nb:+, }$ln"
    done <<<"$out"
    (( seen )) || nb="no verdict"
    [[ -z "$nb" ]] || bad+="${bad:+; }$e: ${nb:0:200}"
  done
  [[ -z "$bad" ]] && return 0
  do_log "WARN ${1:0:12} is not served on dev and prd yet, so the Deployed line stays as it is: ${bad:-no verdict}"
  return 3
}

# spl_issue_dod_get KEY DESC_FILE VALUES_FILE: one read of the issue. DESC_FILE
# gets its description; VALUES_FILE its six dod_* fields as a block (the form
# issue-dod.py reads, one line each), or nothing when every field is unset.
# The issue is gated when VALUES_FILE is not empty or DESC_FILE has a block.
spl_issue_dod_get() {
  local out
  out="$(spl_desk_issue_run get --ref "$1")" || return 1
  out="$(tail -n 1 <<<"$out")"
  jq -er '(.result.issue // .result) | .description // ""' <<<"$out" >"$2" 2>/dev/null &&
    jq -r '(.result.issue // .result) as $i
      | [["dod_ac", "AC verified"], ["dod_review", "Review passed"], ["dod_go", "GO given"],
         ["dod_checks", "Checks green"], ["dod_trace", "Traceability complete"], ["dod_deploy", "Deployed"]]
      | map([.[1], ($i[.[0]] // "" | gsub("\\s+"; " ") | ltrimstr(" ") | rtrimstr(" "))])
      | if all(.[]; .[1] | ascii_downcase | . == "" or . == "to be defined") then empty
        else "Definition of Done:", (.[] | "- \(.[0]): \(.[1])") end' <<<"$out" >"$3" 2>/dev/null ||
    { do_log "FATAL no description of $1 in the hub answer"; return 1; }
}

# spl_issue_dod_values KEY FILE: FILE gets the issue's six values as a block:
# its fields, else the block of its description, else every line `pending`.
spl_issue_dod_values() {
  local desc rc=0 dod="$PROJ_PATH/src/bash/scripts/issue-dod.py"
  desc="$(mktemp)"
  spl_issue_dod_get "$1" "$desc" "$2" || rc=1
  (( rc )) || [[ -s "$2" ]] || python3 "$dod" show "$desc" >"$2" || python3 "$dod" skeleton >"$2" || rc=1
  rm -f "$desc"
  return $rc
}

# spl_issue_dod_close KEY: done when every value has evidence, else exit 3. It
# reads the issue after the write: the hub's answer decides, not what was sent.
spl_issue_dod_close() {
  local miss vals rc=0
  vals="$(mktemp)"
  spl_issue_dod_values "$1" "$vals" || rc=1
  (( rc )) || miss="$(python3 "$PROJ_PATH/src/bash/scripts/issue-dod.py" missing "$vals")" || rc=1
  rm -f "$vals"
  (( rc == 0 )) || { do_log "WARN $1 stays open: its Definition of Done was not read"; return 1; }
  miss="$(paste -sd, - <<<"$miss")"
  if [[ -n "$miss" ]]; then
    do_log "WARN $1 stays open: the Definition of Done lines with no evidence: $miss"
    return 3
  fi
  spl_desk_issue_run update --ref "$1" --status "done" >/dev/null || return 1
  do_log "OK $1 done: every Definition of Done line has evidence"
}
