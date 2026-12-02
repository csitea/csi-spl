#!/bin/bash
#------------------------------------------------------------------------------
# @description Replace the Cloud DNS A record set of ONE name with ONE IPv4
# @description address (SPL-6406): the rrset ends holding exactly IP at TTL,
# @description whatever it held before (an absent rrset is created). Unlike
# @description do_provision_firebase_dns it never unions the old rrdatas.
# @description Runs as the zone project's SA, from its key ($HOME/.gcp/.<org>/
# @description key-<DNS_ZONE_PROJECT>.json, or GCP_SA_KEY_FILE), activated in a
# @description throwaway CLOUDSDK_CONFIG, --account on every call; no key = refuse.
# @description It reads and prints the current rrset first. DRY_RUN=1 (default)
# @description prints the change and stops; DRY_RUN=0 replaces it, reads it back
# @description and fails unless it is exactly IP with TTL. One run per name:
# @description the apex and www are two runs.
# @param DNS_ZONE (required) - the Cloud DNS managed zone name
# @param DNS_ZONE_PROJECT (required) - the GCP project that holds the zone
# @param FQDN (required) - the one record name; a trailing dot is added if missing
# @param IP (required) - the IPv4 address the A rrset will hold, alone
# @param TTL (optional) - the rrset TTL in seconds (default 300)
# @param DRY_RUN (optional) - 1 (default) prints the change, 0 makes it
# @param GCP_SA_KEY_FILE (optional) - the SA key file, instead of the one named by DNS_ZONE_PROJECT
# @example DNS_ZONE=example-com DNS_ZONE_PROJECT=<project> FQDN=www.example.com IP=192.0.2.10 ./run -a do_gcp_dns_set_a
#------------------------------------------------------------------------------
# shellcheck source=../../../lib/bash/funcs/gcp-temp-sdk-config.func.sh
declare -F spl_gcp_temp_sdk_config >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/gcp-temp-sdk-config.func.sh"

# _spl_dns_set_a_inputs: validate the env inputs; sets fqdn, ttl and dry in the
# caller (locals of do_gcp_dns_set_a). Returns 2 on a bad or missing input.
_spl_dns_set_a_inputs() {
  local v o
  for v in DNS_ZONE DNS_ZONE_PROJECT FQDN IP; do
    [[ -n "${!v:-}" ]] || { do_log "FATAL $v must be set (no default)"; return 2; }
  done
  # an octet is 0 or has no leading zero: 010 reads as octal to some parsers
  [[ "$IP" =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] ||
    { do_log "FATAL IP must be an IPv4 address, got: $IP"; return 2; }
  for o in "${BASH_REMATCH[@]:1}"; do
    (( 10#$o <= 255 )) || { do_log "FATAL IP must be an IPv4 address, got: $IP"; return 2; }
  done
  fqdn="${FQDN%.}."
  # every label is non-empty: no "a..b." and no leading dot
  [[ "$fqdn" =~ ^([A-Za-z0-9_][A-Za-z0-9_-]*\.)+$ ]] ||
    { do_log "FATAL FQDN must be one DNS name, got: $FQDN"; return 2; }
  ttl="${TTL:-300}"
  [[ "$ttl" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL TTL must be a positive integer, got: $ttl"; return 2; }
  dry="${DRY_RUN:-1}"
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: $dry"; return 2; }
}

# _spl_dns_set_a_read <account>: print "<ttl> <rrdata,rrdata,...>" of the A
# rrset of $fqdn, or nothing when there is none. Returns 1 when gcloud fails.
_spl_dns_set_a_read() {
  local json
  json="$(gcloud dns record-sets list --zone="$DNS_ZONE" --project="$DNS_ZONE_PROJECT" --account="$1" \
    --name="$fqdn" --type=A --format=json)" || return 1
  jq -r --arg n "$fqdn" '.[] | select(.name == $n and .type == "A") | "\(.ttl) \(.rrdatas | join(","))"' <<<"$json"
}

do_gcp_dns_set_a() {
  local _spl_sdk_saved _spl_sdk_dir
  local fqdn ttl dry key account cur after verb
  _spl_dns_set_a_inputs || return 2
  do_require_bin jq || return 1
  key="${GCP_SA_KEY_FILE:-$HOME/.gcp/.${DNS_ZONE_PROJECT%%-*}/key-${DNS_ZONE_PROJECT}.json}"
  [[ -f "$key" ]] || { do_log "FATAL no SA key for $DNS_ZONE_PROJECT at $key (set GCP_SA_KEY_FILE); the owner account is never used"; return 1; }

  spl_gcp_temp_sdk_config || return 1
  trap 'spl_gcp_temp_sdk_config_restore; trap - RETURN' RETURN
  account="$(do_gcp_activate_sa_key "$key")" || return 1
  do_gcp_log_identity "$DNS_ZONE_PROJECT" "$account" do_gcp_dns_set_a

  cur="$(_spl_dns_set_a_read "$account")" ||
    { do_log "FATAL cannot read the A rrset $fqdn in zone $DNS_ZONE of $DNS_ZONE_PROJECT as $account"; return 1; }
  do_log "INFO current A $fqdn: ${cur:-<none>}"
  [[ "$cur" != "$ttl $IP" ]] || { do_log "OK A $fqdn already is $ttl $IP; nothing to change"; return 0; }
  if [[ -n "$cur" ]]; then verb=update; else verb=create; fi
  if [[ "$dry" == 1 ]]; then
    do_log "OK DRY_RUN would change A $fqdn: ${cur:-<none>} -> $ttl $IP"
    do_log "OK DRY_RUN would run: gcloud dns record-sets $verb $fqdn --type=A --rrdatas=$IP --ttl=$ttl --zone=$DNS_ZONE --project=$DNS_ZONE_PROJECT --account=$account"
    do_log "OK DRY_RUN nothing changed. Re-run with DRY_RUN=0 to replace it."
    return 0
  fi

  gcloud dns record-sets "$verb" "$fqdn" --type=A --rrdatas="$IP" --ttl="$ttl" \
    --zone="$DNS_ZONE" --project="$DNS_ZONE_PROJECT" --account="$account" --quiet ||
    { do_log "FATAL gcloud dns record-sets $verb $fqdn failed"; return 1; }
  after="$(_spl_dns_set_a_read "$account")" ||
    { do_log "FATAL cannot read back the A rrset $fqdn"; return 1; }
  [[ "$after" == "$ttl $IP" ]] ||
    { do_log "ERROR read-back of A $fqdn is '${after:-<none>}', want '$ttl $IP'"; return 1; }
  do_log "OK A $fqdn: ${cur:-<none>} -> $after"
}
