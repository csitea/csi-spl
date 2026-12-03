#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Delete one LiveDNS rrset (name + type). MUTATING. Dry-run
#              unless CONFIRM=yes. Same guards as do_gandi_set_dns_record:
#              @ A/AAAA/CNAME refused everywhere, www A/AAAA/CNAME refused on
#              the cnf base domain and allowed elsewhere only with
#              GANDI_ALLOW_WWW_DOMAIN=DOMAIN. Saves every rrset at the name
#              first (the rollback for do_gandi_restore_dns_record) and prints
#              the file path; the file holds records, never a token.
# @param RRSET_NAME (required) - relative name (e.g. www or dev)
# @param RRSET_TYPE (required) - A, AAAA, CNAME, TXT, ...
# @param DOMAIN - optional: override cnf env.dns.BASE_DOMAIN
# @param CONFIRM - optional: yes to apply
# @param GANDI_ALLOW_WWW_DOMAIN - optional: the one non-base domain whose www A/AAAA/CNAME may change
# @param GANDI_ROLLBACK_DIR - optional: where the before-state is saved (default $HOME/.gandi/rollback)
# @example DOMAIN=example.net GANDI_ALLOW_WWW_DOMAIN=example.net RRSET_NAME=www RRSET_TYPE=CNAME ./run -a do_gandi_delete_dns_record
# @arg --domain DOMAIN
# @arg --rrset-name RRSET_NAME
# @arg --rrset-type RRSET_TYPE
#------------------------------------------------------------------------------
do_gandi_delete_dns_record() {
  local domain name type type_up saved out rb_cmd
  domain="$(_gandi_domain)" || return 1
  domain="$(_gandi_norm "$domain")"
  name="$(_gandi_norm "${RRSET_NAME:?set RRSET_NAME (e.g. www or dev)}")"
  type="${RRSET_TYPE:?set RRSET_TYPE (e.g. A, CNAME, TXT)}"
  command -v jq >/dev/null 2>&1 || { do_log "FATAL jq is not installed"; return 1; }
  type_up=$(printf '%s' "$type" | tr '[:lower:]' '[:upper:]')
  _gandi_guard_name "$name" "$type_up" "$domain" || return 1

  saved="$(_gandi_save_rrset "$domain" "$name")" || return 1
  do_log "INFO before-state of ${name}.${domain} saved: ${saved}"
  rb_cmd="DOMAIN=${domain}${GANDI_ALLOW_WWW_DOMAIN:+ GANDI_ALLOW_WWW_DOMAIN=${GANDI_ALLOW_WWW_DOMAIN}} RRSET_NAME=${name} ROLLBACK_JSON=${saved} ./run -a do_gandi_restore_dns_record"
  if ! jq -e --arg t "$type_up" 'any(.[]; .rrset_type == $t)' "$saved" >/dev/null 2>&1; then
    do_log "INFO ${type_up} ${name}.${domain} does not exist: nothing to delete"
    return 0
  fi
  do_log "WARNING deleting ${type_up} ${name}.${domain}: $(jq -c --arg t "$type_up" '.[] | select(.rrset_type == $t) | .rrset_values' "$saved")"
  if [[ "${CONFIRM:-}" != "yes" ]]; then
    do_log "INFO dry-run: re-run with CONFIRM=yes to apply. Rollback: ${rb_cmd}"
    return 0
  fi
  out="$(_gandi_api DELETE "/livedns/domains/${domain}/records/${name}/${type_up}")" || return 1
  do_log "OK ${type_up} ${name}.${domain} deleted${out:+: $(jq -rc '.message // .' <<<"$out" 2>/dev/null || echo "$out")}"
  do_log "INFO rollback: ${rb_cmd}"
}
