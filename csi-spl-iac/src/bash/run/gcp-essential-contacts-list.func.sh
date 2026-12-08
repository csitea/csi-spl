#!/bin/bash
#------------------------------------------------------------------------------
# @description List the Essential Contacts of the org (cnf env.gcp.gcp_org_id):
# @description email, notification categories, language, validation state.
# @description Read-only. Runs as the per-env project SA (ENV, default prd) in a
# @description private gcloud config, --account on every call, never the owner.
# @description On a failure it says what unblocks it: the API on the SA's own
# @description project (do_gcp_essential_contacts_set) or the org role.
# @param ENV (optional) - dev or prd, the project SA that reads (default prd)
# @param GCP_ORG_ID (optional) - the org id; default cnf env.gcp.gcp_org_id
# @example ENV=prd ./run -a do_gcp_essential_contacts_list
#------------------------------------------------------------------------------
do_gcp_essential_contacts_list() {
  local json
  do_gcp_essential_contacts_pin || return 1
  json=$(do_gcp_essential_contacts_json) || return 1
  do_log "INFO ${EC_ORG} has $(jq 'length' <<<"${json}") Essential Contact(s)"
  jq -r '.[] | [(.name | split("/") | last), .email, (.notificationCategorySubscriptions // [] | sort | join(",")), (.languageTag // "-"), (.validationState // "-")] | @tsv' <<<"${json}" \
    | awk 'BEGIN { print "ID\tEMAIL\tCATEGORIES\tLANGUAGE\tVALIDATION" } { print }'
}
