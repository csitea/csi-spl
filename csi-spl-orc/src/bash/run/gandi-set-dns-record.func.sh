#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Upsert one LiveDNS record. MUTATING. Dry-run unless CONFIRM=yes.
#              REFUSES apex @ A/AAAA/CNAME on every domain, and www A/AAAA/CNAME
#              on the cnf base domain always (Gandi parking / webredir). On
#              another domain www is allowed only when GANDI_ALLOW_WWW_DOMAIN
#              equals DOMAIN; an upsert that would sit next to a CNAME on www
#              is refused and names do_gandi_delete_dns_record. Tenant records
#              are * / dev / *.dev, including the wildcard A/CNAME/TXT.
# @param RRSET_NAME (required) - relative name (e.g. * or dev)
# @param RRSET_TYPE (required) - A, CNAME, TXT, ...
# @param RRSET_VALUES (required) - comma-separated rdata
# @param RRSET_TTL - optional: seconds (default 300)
# @param CONFIRM - optional: yes to apply
# @param DOMAIN - optional: override cnf env.dns.BASE_DOMAIN
# @param GANDI_ALLOW_WWW_DOMAIN - optional: the one non-base domain whose www A/AAAA/CNAME may change
# @example RRSET_NAME=* RRSET_TYPE=A RRSET_VALUES=192.0.2.10 ./run -a do_gandi_set_dns_record
# @example DOMAIN=example.net GANDI_ALLOW_WWW_DOMAIN=example.net RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10 ./run -a do_gandi_set_dns_record
# @arg --domain DOMAIN
# @arg --rrset-name RRSET_NAME
# @arg --rrset-type RRSET_TYPE
# @arg --rrset-values RRSET_VALUES
# @arg --rrset-ttl RRSET_TTL
#------------------------------------------------------------------------------
do_gandi_set_dns_record() {
  local domain name type ttl values json type_up
  domain="$(_gandi_domain)" || return 1
  domain="$(_gandi_norm "$domain")"
  name="$(_gandi_norm "${RRSET_NAME:?set RRSET_NAME (e.g. * or dev)}")"
  type="${RRSET_TYPE:?set RRSET_TYPE (e.g. A, CNAME, TXT)}"
  ttl="${RRSET_TTL:-300}"
  values="${RRSET_VALUES:?set RRSET_VALUES=comma,separated}"
  command -v jq >/dev/null 2>&1 || { do_log "FATAL jq is not installed"; return 1; }

  type_up=$(printf '%s' "$type" | tr '[:lower:]' '[:upper:]')
  _gandi_guard_name "$name" "$type_up" "$domain" || {
    do_log "FATAL tenant records are * / dev / *.dev"
    return 1
  }
  if [[ "$name" == "www" ]]; then
    _gandi_www_cname_conflict "$domain" "$type_up" || return 1
  fi

  json="$(jq -nc --arg ttl "$ttl" --arg vals "$values" \
    '{rrset_ttl: ($ttl|tonumber), rrset_values: ($vals|split(",") | map(gsub("^\\s+|\\s+$";"")))}')"

  do_log "WARNING upserting ${type_up} ${name}.${domain} ttl=${ttl} -> ${values}"
  if [[ "${CONFIRM:-}" != "yes" ]]; then
    do_log "INFO dry-run: re-run with CONFIRM=yes to apply. Payload: ${json}"
    return 0
  fi
  local out
  out="$(_gandi_api PUT "/livedns/domains/${domain}/records/${name}/${type_up}" "$json")" || return 1
  do_log "OK record ${type_up} ${name}.${domain} upserted: $(echo "$out" | jq -rc '.message // .' 2>/dev/null || echo "$out")"
}

# A CNAME cannot share a name with any other type: reads www's rrsets and
# refuses (dry run included, so the plan shows it) an upsert that would mix
# a CNAME with A/AAAA, naming the delete op that clears the way first.
_gandi_www_cname_conflict() {
  local domain="$1" type_up="$2" cur clash
  cur="$(_gandi_api GET "/livedns/domains/${domain}/records/www")" || return 1
  if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$cur"; then
    do_log "FATAL GET www.${domain} did not return a record list, so a CNAME clash cannot be ruled out: $(jq -rc '.message // .' <<<"$cur" 2>/dev/null || echo "$cur")"
    return 1
  fi
  if [[ "$type_up" == CNAME ]]; then
    clash="$(jq -r '[.[]? | .rrset_type | select(. != "CNAME")] | join(",")' <<<"$cur")"
  else
    clash="$(jq -r '[.[]? | .rrset_type | select(. == "CNAME")] | join(",")' <<<"$cur")"
  fi
  [[ -z "$clash" ]] && return 0
  do_log "FATAL www.${domain} holds ${clash}: a CNAME cannot coexist with another type on one name"
  local t
  for t in ${clash//,/ }; do
    do_log "FATAL first: DOMAIN=${domain} GANDI_ALLOW_WWW_DOMAIN=${domain} RRSET_NAME=www RRSET_TYPE=${t} ./run -a do_gandi_delete_dns_record"
  done
  return 1
}
