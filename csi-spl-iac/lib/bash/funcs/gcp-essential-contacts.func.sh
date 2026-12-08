#!/bin/bash
#------------------------------------------------------------------------------
# @description The shared body of do_gcp_essential_contacts_{list,set}: pin the
# @description per-env project SA (ENV, default prd) in a private gcloud config
# @description and resolve the org from cnf env.gcp.gcp_org_id (GCP_ORG_ID
# @description overrides). Exports PROJ_ID, GCP_ACCOUNT and EC_ORG. Never the
# @description owner account (do_gcp_pin_account refuses it).
# @example do_gcp_essential_contacts_pin || return 1
#------------------------------------------------------------------------------
do_gcp_essential_contacts_pin() {
  export ENV="${ENV:-prd}"
  command -v gcloud &>/dev/null || { do_log "FATAL gcloud is not installed"; return 1; }
  command -v jq &>/dev/null || { do_log "FATAL jq is not installed"; return 1; }
  do_gcp_spl_proj_id || return 1
  do_gcp_pin_account || return 1
  EC_ORG=$(do_gcp_org_id)
  [[ "${EC_ORG}" =~ ^[0-9]+$ ]] \
    || { do_log "FATAL no numeric org id: set cnf env.gcp.gcp_org_id or GCP_ORG_ID, got '${EC_ORG}'"; return 1; }
  export EC_ORG
}

#------------------------------------------------------------------------------
# @description Print the org's Essential Contacts as a JSON array. On a failure
# @description logs why and what unblocks it (the API is off on the SA's own
# @description project, or the SA lacks the org role: the one org-admin command
# @description the owner runs), and returns 1.
# @example json=$(do_gcp_essential_contacts_json) || return 1
#------------------------------------------------------------------------------
do_gcp_essential_contacts_json() {
  local out rc errf
  # stderr apart: a gcloud warning on stderr must not spoil the JSON
  errf=$(mktemp) || return 1
  out=$(gcloud essential-contacts list --organization="${EC_ORG}" --account="${GCP_ACCOUNT}" --format=json 2>"${errf}")
  rc=$?
  if [[ ${rc} -eq 0 ]] && jq -e 'type == "array"' >/dev/null 2>&1 <<<"${out}"; then
    rm -f "${errf}"
    printf '%s' "${out}"
    return 0
  fi
  out="$(cat "${errf}")${out}"
  rm -f "${errf}"
  do_log "ERROR gcloud essential-contacts list --organization=${EC_ORG} failed as ${GCP_ACCOUNT} (rc=${rc}): ${out}" >&2
  do_gcp_essential_contacts_hint "${out}"
  return 1
}

#------------------------------------------------------------------------------
# @description Given a failed gcloud call's output, log what unblocks it on
# @description stderr: the API enable, or the one org-admin grant the owner
# @description runs. Logs nothing for any other error.
# @example do_gcp_essential_contacts_hint "${out}"
#------------------------------------------------------------------------------
do_gcp_essential_contacts_hint() {
  local out="$1"
  if [[ "${out}" == *SERVICE_DISABLED* || "${out}" == *"has not been used in project"* ]]; then
    do_log "INFO the Essential Contacts API is off on ${PROJ_ID} (or was enabled minutes ago: wait, then retry): ENV=${ENV} DRY_RUN=0 ./run -a do_gcp_essential_contacts_set enables it" >&2
  elif [[ "${out}" == *PERMISSION_DENIED* || "${out}" == *"does not have permission"* ]]; then
    do_log "INFO ${GCP_ACCOUNT} lacks the org role. An org admin (the owner) runs once: gcloud organizations add-iam-policy-binding ${EC_ORG} --member=serviceAccount:${GCP_ACCOUNT} --role=roles/essentialcontacts.admin --account=<org-admin>" >&2
  fi
}
