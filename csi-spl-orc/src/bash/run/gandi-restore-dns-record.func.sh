#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Restore every LiveDNS rrset of one name from a saved GET of
#              that name (the file do_gandi_delete_dns_record prints). MUTATING.
#              Dry-run unless CONFIRM=yes. PUT /records/<name> replaces ALL
#              types at the name with the rollback's. Same guards as
#              do_gandi_set_dns_record, applied to every type in the rollback
#              and every type at the name now. Saves the current state first
#              and prints its path; the files hold records, never a token.
# @param RRSET_NAME (required) - relative name (e.g. www)
# @param ROLLBACK_JSON (required) - file (or inline JSON) of the saved GET: a non-empty rrset array
# @param DOMAIN - optional: override cnf env.dns.BASE_DOMAIN
# @param CONFIRM - optional: yes to apply
# @param GANDI_ALLOW_WWW_DOMAIN - optional: the one non-base domain whose www A/AAAA/CNAME may change
# @param GANDI_ROLLBACK_DIR - optional: where the before-state is saved (default $HOME/.gandi/rollback)
# @example DOMAIN=example.net GANDI_ALLOW_WWW_DOMAIN=example.net RRSET_NAME=www ROLLBACK_JSON=<saved.json> ./run -a do_gandi_restore_dns_record
# @arg --domain DOMAIN
# @arg --rrset-name RRSET_NAME
# @arg --rollback-json ROLLBACK_JSON
#------------------------------------------------------------------------------
do_gandi_restore_dns_record() {
  local domain name rb items t saved out
  domain="$(_gandi_domain)" || return 1
  domain="$(_gandi_norm "$domain")"
  name="$(_gandi_norm "${RRSET_NAME:?set RRSET_NAME (e.g. www)}")"
  rb="${ROLLBACK_JSON:?set ROLLBACK_JSON=<file printed by do_gandi_delete_dns_record>}"
  command -v jq >/dev/null 2>&1 || { do_log "FATAL jq is not installed"; return 1; }
  [[ -f "$rb" ]] && rb="$(cat "$rb")"
  if ! jq -e --arg n "$name" 'type == "array" and length > 0
        and all(.[]; ((.rrset_name // $n) | ascii_downcase | sub("\\.+$"; "")) == $n
          and (.rrset_type | type) == "string" and (.rrset_type | length) > 0
          and (.rrset_values | type) == "array" and (.rrset_values | length) > 0
          and all(.rrset_values[]; type == "string"))' >/dev/null 2>&1 <<<"$rb"; then
    do_log "FATAL ROLLBACK_JSON is not a non-empty rrset array of ${name}, each with a type and a non-empty string rrset_values (an empty name is a delete: use do_gandi_delete_dns_record)"
    return 1
  fi
  items="$(jq -c '{items: [.[] | {rrset_type: (.rrset_type | ascii_upcase), rrset_values} + (if .rrset_ttl then {rrset_ttl} else {} end)]}' <<<"$rb")"
  for t in $(jq -r '.[].rrset_type' <<<"$rb"); do
    _gandi_guard_name "$name" "$t" "$domain" || return 1
  done

  saved="$(_gandi_save_rrset "$domain" "$name")" || return 1
  do_log "INFO before-state of ${name}.${domain} saved: ${saved}"
  for t in $(jq -r '.[].rrset_type' "$saved"); do
    _gandi_guard_name "$name" "$t" "$domain" || return 1
  done
  do_log "WARNING replacing every rrset of ${name}.${domain} with: ${items}"
  if [[ "${CONFIRM:-}" != "yes" ]]; then
    do_log "INFO dry-run: re-run with CONFIRM=yes to apply."
    return 0
  fi
  out="$(_gandi_api PUT "/livedns/domains/${domain}/records/${name}" "$items")" || return 1
  do_log "OK ${name}.${domain} restored: $(jq -rc '.message // .' <<<"$out" 2>/dev/null || echo "$out")"
}
