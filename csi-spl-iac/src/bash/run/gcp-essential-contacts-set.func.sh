#!/bin/bash
#------------------------------------------------------------------------------
# @description Make ESSENTIAL_CONTACT_EMAIL an Essential Contact of the org (cnf
# @description env.gcp.gcp_org_id) for TECHNICAL, SECURITY, SUSPENSION and LEGAL.
# @description First switches on essentialcontacts.googleapis.com on the SA's
# @description own project when it is off (the API's consumer), and then stops:
# @description the API takes a few minutes to answer, and the contact write
# @description waits for its own dry run on the next run. Idempotent: an
# @description existing contact for the address is updated to the union of its
# @description categories and these four (none is dropped), never duplicated;
# @description already covered = nothing to do. More than one contact for the
# @description address is refused. Runs as the per-env project SA (ENV, default
# @description prd), --account on every call, never the owner. DRY RUN unless
# @description DRY_RUN=0. The address comes from the env only, never from git.
# @param ESSENTIAL_CONTACT_EMAIL (required) - the address to subscribe
# @param ENV (optional) - dev or prd, the project SA that writes (default prd)
# @param GCP_ORG_ID (optional) - the org id; default cnf env.gcp.gcp_org_id
# @param ESSENTIAL_CONTACT_LANGUAGE (optional) - language of a new contact (default en)
# @param DRY_RUN (optional) - 1 (default): read and report. 0: enable, create or update.
# @example ESSENTIAL_CONTACT_EMAIL=<address> ./run -a do_gcp_essential_contacts_set
# @example ESSENTIAL_CONTACT_EMAIL=<address> DRY_RUN=0 ./run -a do_gcp_essential_contacts_set
#------------------------------------------------------------------------------
do_gcp_essential_contacts_set() {
  local email="${ESSENTIAL_CONTACT_EMAIL:-}" dry_run="${DRY_RUN:-1}" json matches n
  [[ "${email}" == ?*@?*.?* ]] || { do_log "FATAL ESSENTIAL_CONTACT_EMAIL must be an email address (no default), got: '${email}'"; return 1; }
  [[ "${dry_run}" == 0 || "${dry_run}" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: ${dry_run}"; return 1; }
  do_gcp_essential_contacts_pin || return 1

  _do_gcp_essential_contacts_api_on "${dry_run}" || return $(( $? >= 2 ? 0 : 1 ))
  json=$(do_gcp_essential_contacts_json) || return 1
  matches=$(jq -c --arg e "${email}" '[.[] | select((.email | ascii_downcase) == ($e | ascii_downcase))]' <<<"${json}")
  n=$(jq 'length' <<<"${matches}")
  if (( n > 1 )); then
    do_log "FATAL ${EC_ORG} has ${n} contacts for ${email}: refusing to pick one, remove the duplicates first"
    return 1
  fi
  if (( n == 0 )); then
    _do_gcp_essential_contacts_create "${email}" "${dry_run}"
  else
    _do_gcp_essential_contacts_update "$(jq -c '.[0]' <<<"${matches}")" "${dry_run}"
  fi
}

# the four categories the owner's order names (gcloud takes them lower case)
_EC_WANT='["TECHNICAL","SECURITY","SUSPENSION","LEGAL"]'

# 0: the API is on; 2: dry run and it is off; 3: just enabled, stop this run
# (the contacts are read and written on the next one); 1: failure
_do_gcp_essential_contacts_api_on() {
  local dry_run="$1" api=essentialcontacts.googleapis.com enabled rc
  enabled=$(gcloud services list --enabled --project="${PROJ_ID}" --account="${GCP_ACCOUNT}" --format='value(config.name)' 2>&1)
  rc=$?
  [[ ${rc} -eq 0 ]] || { do_log "FATAL cannot list the enabled services of ${PROJ_ID} (rc=${rc}): ${enabled}"; return 1; }
  if grep -qx "${api}" <<<"${enabled}"; then
    do_log "OK ${api} is enabled on ${PROJ_ID}"
    return 0
  fi
  if [[ "${dry_run}" == 1 ]]; then
    do_log "INFO DRY_RUN would run: gcloud services enable ${api} --project=${PROJ_ID} --account=${GCP_ACCOUNT}"
    do_log "OK DRY_RUN complete: the API is off, so the contacts cannot be read yet. Re-run with DRY_RUN=0 to enable it."
    return 2
  fi
  gcloud services enable "${api}" --project="${PROJ_ID}" --account="${GCP_ACCOUNT}" \
    || { do_log "FATAL gcloud services enable ${api} failed on ${PROJ_ID} as ${GCP_ACCOUNT}"; return 1; }
  do_log "OK enabled ${api} on ${PROJ_ID}. Wait a few minutes, then run the dry run again to read the contacts."
  return 3
}

_do_gcp_essential_contacts_create() {
  local email="$1" dry_run="$2" cats out lang="${ESSENTIAL_CONTACT_LANGUAGE:-en}"
  cats=$(jq -r 'map(ascii_downcase) | join(",")' <<<"${_EC_WANT}")
  local cmd=(gcloud essential-contacts create --email="${email}" --notification-categories="${cats}" --language="${lang}" --organization="${EC_ORG}" --account="${GCP_ACCOUNT}")
  if [[ "${dry_run}" == 1 ]]; then
    do_log "INFO DRY_RUN would run: ${cmd[*]}"
    do_log "OK DRY_RUN complete: nothing was created. Re-run with DRY_RUN=0 to create."
    return 0
  fi
  out=$("${cmd[@]}" 2>&1 >/dev/null) || {
    do_log "FATAL creating the contact ${email} on ${EC_ORG} failed: ${out}"
    do_gcp_essential_contacts_hint "${out}"
    return 1
  }
  do_log "OK created ${email} on ${EC_ORG} for ${cats}"
}

_do_gcp_essential_contacts_update() {
  local contact="$1" dry_run="$2" id missing cats out
  id=$(jq -r '.name | split("/") | last' <<<"${contact}")
  missing=$(jq -r --argjson w "${_EC_WANT}" '$w - (.notificationCategorySubscriptions // []) | join(",")' <<<"${contact}")
  if [[ -z "${missing}" ]]; then
    do_log "OK contact ${id} ($(jq -r .email <<<"${contact}")) already has $(jq -r --argjson w "${_EC_WANT}" '$w | join(",")' <<<"${contact}"): nothing to do"
    return 0
  fi
  cats=$(jq -r --argjson w "${_EC_WANT}" '(.notificationCategorySubscriptions // []) + $w | unique | map(ascii_downcase) | join(",")' <<<"${contact}")
  local cmd=(gcloud essential-contacts update "${id}" --notification-categories="${cats}" --organization="${EC_ORG}" --account="${GCP_ACCOUNT}")
  if [[ "${dry_run}" == 1 ]]; then
    do_log "INFO contact ${id} lacks ${missing}; DRY_RUN would run: ${cmd[*]}"
    do_log "OK DRY_RUN complete: nothing was updated. Re-run with DRY_RUN=0 to update."
    return 0
  fi
  out=$("${cmd[@]}" 2>&1 >/dev/null) || {
    do_log "FATAL updating the contact ${id} on ${EC_ORG} failed: ${out}"
    do_gcp_essential_contacts_hint "${out}"
    return 1
  }
  do_log "OK updated contact ${id} on ${EC_ORG}: added ${missing}, now ${cats}"
}
