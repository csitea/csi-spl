#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Shared Gandi API v5 helpers (token + curl). Not actions (no do_ prefix).
#
# Morph of dob-luk-iac lib/bash/funcs/gandi-api.func.sh for spool orc
# (007 T014 follow-up): public DNS is Gandi LiveDNS, not Cloud DNS.
# Domain: $DOMAIN, else cnf env.dns.BASE_DOMAIN (never a hostname literal).
#
# Auth: $GANDI_PAT -> $GANDI_TOKEN -> $HOME/.gandi/.<org>/token (mode 600).
# org is cnf env.ORG or $ORG. Never hardcode a token.
# GANDI_AUTH_SCHEME default Bearer; GANDI_API_BASE overridable.
#------------------------------------------------------------------------------

_gandi_cnf_all() {
  printf '%s' "${APP_PATH:?APP_PATH is not set}/csi-spl-cnf/csi-spl/all.env.yaml"
}

_gandi_org() {
  local org="${ORG:-}" f
  if [[ -z "$org" && -n "${APP_PATH:-}" ]]; then
    f="${APP_PATH}/csi-spl-cnf/csi-spl/dev.env.yaml"
    [[ -f "$f" ]] && org=$(yq -r '.env.ORG // ""' "$f" 2>/dev/null) || true
  fi
  if [[ -z "$org" || "$org" == null ]]; then
    do_log "FATAL ORG is empty (set ORG or cnf env.ORG)" >&2
    return 1
  fi
  printf '%s' "$org"
}

_gandi_token() {
  local org tok f
  org="$(_gandi_org)" || return 1
  tok="${GANDI_PAT:-${GANDI_TOKEN:-}}"
  if [[ -z "$tok" ]]; then
    f="${HOME}/.gandi/.${org}/token"
    [[ -f "$f" ]] && tok="$(tr -d ' \t\r\n' < "$f")"
  fi
  if [[ -z "$tok" ]]; then
    do_log "FATAL no Gandi API token. Set GANDI_PAT, or write a Personal Access Token to ~/.gandi/.${org}/token (chmod 600)." >&2
    return 1
  fi
  printf '%s' "$tok"
}

# $DOMAIN wins; else cnf env.dns.BASE_DOMAIN (the single source).
_gandi_domain() {
  local d="${DOMAIN:-}"
  if [[ -n "$d" && "$d" != null ]]; then
    printf '%s' "$d"
    return 0
  fi
  _gandi_base_domain
}

# cnf env.dns.BASE_DOMAIN only; $DOMAIN never overrides it (the guards
# compare against it).
_gandi_base_domain() {
  local d cnf
  cnf="$(_gandi_cnf_all)"
  [[ -f "$cnf" ]] || { do_log "FATAL missing $cnf (APP_PATH=${APP_PATH:-unset})" >&2; return 1; }
  d=$(yq -r '.env.dns.BASE_DOMAIN // ""' "$cnf")
  [[ -n "$d" && "$d" != null && "$d" == *.* ]] || {
    do_log "FATAL set DOMAIN or env.dns.BASE_DOMAIN in $cnf" >&2
    return 1
  }
  printf '%s' "$d"
}

# usage: _gandi_norm <name-or-domain>  -> lower case, trailing dots stripped
# DNS names compare case-insensitively and a trailing dot is the root: every
# guard comparison runs on this form, so WWW, www. and EXAMPLE.TEST. match.
_gandi_norm() {
  local s="${1,,}"
  while [[ "$s" == *. ]]; do s="${s%.}"; done
  printf '%s' "$s"
}

# usage: _gandi_guard_name <name> <type> <domain>
# @ A/AAAA/CNAME: refused on every domain (Gandi parking / webredir).
# www A/AAAA/CNAME: refused on the cnf base domain and any domain under it,
# always; on another domain only when GANDI_ALLOW_WWW_DOMAIN names exactly
# that domain. Names and domains are compared in _gandi_norm form.
_gandi_guard_name() {
  local name type_up domain base allow
  name="$(_gandi_norm "$1")"
  type_up=$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')
  domain="$(_gandi_norm "$3")"
  case "$type_up" in A|AAAA|CNAME) ;; *) return 0 ;; esac
  case "$name" in
    @)
      do_log "FATAL refusing to change ${type_up} @ on ${domain} (apex stays on Gandi parking)"
      return 1
      ;;
    www)
      base="$(_gandi_base_domain)" || return 1
      base="$(_gandi_norm "$base")"
      if [[ "$domain" == "$base" || "$domain" == *."$base" ]]; then
        do_log "FATAL refusing to change ${type_up} www on the base domain or under it (Gandi webredir; no allow lifts it)"
        return 1
      fi
      allow="$(_gandi_norm "${GANDI_ALLOW_WWW_DOMAIN:-}")"
      if [[ -z "$allow" || "$allow" != "$domain" ]]; then
        do_log "FATAL refusing to change ${type_up} www.${domain}: set GANDI_ALLOW_WWW_DOMAIN=${domain} to allow it"
        return 1
      fi
      do_log "WARNING www.${domain} ${type_up} allowed by GANDI_ALLOW_WWW_DOMAIN"
      ;;
  esac
  return 0
}

# usage: _gandi_save_rrset <domain> <name>  -> prints the saved file path
# Saves the GET of every rrset at <name> (the rollback input of
# do_gandi_restore_dns_record) under GANDI_ROLLBACK_DIR (default
# $HOME/.gandi/rollback). The file holds records only, never a token.
_gandi_save_rrset() {
  local domain="$1" name="$2" dir f out
  dir="${GANDI_ROLLBACK_DIR:-${HOME}/.gandi/rollback}"
  ( umask 077; mkdir -p "$dir" ) || return 1
  f="${dir}/${domain}-${name//\*/_star_}-$(date -u +%Y%m%dT%H%M%SZ)-$$.json"
  out="$(_gandi_api GET "/livedns/domains/${domain}/records/${name}")" || return 1
  if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$out"; then
    do_log "FATAL GET ${name}.${domain} did not return a record list: $(jq -rc '.message // .' <<<"$out" 2>/dev/null || echo "$out")" >&2
    return 1
  fi
  ( umask 077; printf '%s\n' "$out" >"$f" ) || return 1
  printf '%s' "$f"
}

# usage: _gandi_api <METHOD> <path> [json_body]  (path starts with /)
# GANDI_MAX_TIME bounds --max-time (default 30). A timeout returns curl exit 28.
# The token never rides curl's argv (visible in ps): it goes in a -K config
# file, 0600, removed after the call.
_gandi_api() {
  local method="$1" path="$2" body="${3:-}"
  local base="${GANDI_API_BASE:-https://api.gandi.net/v5}"
  local scheme="${GANDI_AUTH_SCHEME:-Bearer}"
  local tok hdr rc
  command -v curl >/dev/null 2>&1 || { do_log "FATAL curl is not installed" >&2; return 1; }
  tok="$(_gandi_token)" || return 1
  hdr="$(mktemp)" || return 1
  ( umask 077; printf 'header = "Authorization: %s %s"\n' "$scheme" "$tok" >"$hdr"; )
  local -a args=(-sS --connect-timeout 10 --max-time "${GANDI_MAX_TIME:-30}" -X "$method" -K "$hdr" -H "Accept: application/json")
  [[ -n "$body" ]] && args+=(-H "Content-Type: application/json" -d "$body")
  curl "${args[@]}" "${base}${path}"
  rc=$?
  rm -f "$hdr"
  return $rc
}
