#!/bin/bash
#------------------------------------------------------------------------------
# spl_hub_operator_call — CLE-77780: call the hub's operator invite surface
# (/v1/operator/*) from the box, so the HUB on Cloud Run creates the invite and
# sends its mail from GCP. No box ever dials SMTP (the home IPv6 egress that
# timed out for 70 s). The box authenticates as the pinned env service account
# (do_gcp_pin_account: its key, never the owner account) with a Google id token
# minted for the hub's own URL; the hub checks that audience and the SA email
# against SPOOL_HUB_OPERATOR_AUDIENCE / SPOOL_HUB_OPERATOR_EMAILS.
#------------------------------------------------------------------------------

# spl_hub_operator_url — set SPL_HUB_URL to the env's hub API origin
# (https://<env.dns.api_fqdn>): the audience the box mints the id token for and
# the host it calls. Needs do_spl_cloud_cnf (SPL_CNF) to have run.
spl_hub_operator_url() {
  [[ -n "${SPL_CNF:-}" ]] || { do_log "FATAL SPL_CNF is empty (do_spl_cloud_cnf did not run)"; return 1; }
  SPL_HUB_URL="https://$(yq -r '.env.dns.api_fqdn // ""' "$SPL_CNF")"
  [[ "$SPL_HUB_URL" != https:// ]] || { do_log "FATAL env.dns.api_fqdn is not set in $SPL_CNF: no hub URL for the operator route"; return 1; }
  export SPL_HUB_URL
}

# spl_hub_operator_call <METHOD> <PATH> [JSON_BODY | @<file>]
# Preconditions: do_spl_cloud_cnf (SPL_HUB_URL) and
# do_gcp_pin_account (GCP_ACCOUNT, a private CLOUDSDK_CONFIG) have run.
# On success sets SPL_HUB_OP_STATUS (the HTTP code) and SPL_HUB_OP_BODY (the
# response body) and returns 0 even for an HTTP 4xx/5xx — the caller reads the
# code. Returns non-zero only when no token could be minted or no HTTP response
# came back; the FATAL line then has curl's exit code (126 or 127: curl was not
# started, 28: the time cap). A body of any size reaches curl on stdin, never as
# an argument: Linux refuses one of 128 KiB or more (SPL-10304). "@<file>" sends
# that file's content; no readable file there is an error. The id token reaches
# curl over a pipe (-K <(...)): never in argv, never exported, and neither it
# nor the answer is ever a file, so a stopped run leaves nothing behind and two
# runs share nothing (SPL-10062). SPL_HUB_OP_MAX_TIME (optional, default 30): curl's
# cap in whole seconds, for the one caller whose request may run longer.
# @output SPL_HUB_OP_STATUS — the HTTP code
# @output SPL_HUB_OP_BODY — the response body
spl_hub_operator_call() {
  local method="$1" path="$2" body="${3:-}" max="${SPL_HUB_OP_MAX_TIME:-30}"
  [[ "$max" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL SPL_HUB_OP_MAX_TIME must be whole seconds, got: '$max'"; return 1; }
  [[ -n "${SPL_HUB_URL:-}" ]] || { do_log "FATAL SPL_HUB_URL is empty (do_spl_cloud_cnf did not run)"; return 1; }
  [[ -n "${GCP_ACCOUNT:-}" ]] || { do_log "FATAL GCP_ACCOUNT is empty (do_gcp_pin_account did not run)"; return 1; }
  [[ "$body" != @* || -r "${body:1}" ]] || { do_log "FATAL the body for $path starts with @ and names no readable file"; return 1; }
  local +x tok
  tok="$(gcloud auth print-identity-token --audiences="$SPL_HUB_URL" --account="$GCP_ACCOUNT" 2>/dev/null)"
  [[ -n "$tok" ]] || { do_log "FATAL could not mint an id token as $GCP_ACCOUNT for audience $SPL_HUB_URL"; return 1; }
  # curl writes the body, then its 3-digit code (-w), to the one pipe
  local -a args=(-sS -m "$max" -o /dev/stdout -w '%{http_code}' -X "$method")
  [[ -z "$body" ]] || args+=(-H 'Content-Type: application/json')
  if [[ "$body" == @* ]]; then args+=(--data "$body"); body=""
  elif [[ -n "$body" ]]; then args+=(--data-binary @-); fi
  local resp rc=0 code
  resp="$(curl -K <(printf 'header = "Authorization: Bearer %s"\n' "$tok") "${args[@]}" "$SPL_HUB_URL$path" \
    2>/dev/null < <(printf '%s' "$body" 2>/dev/null))" || rc=$?
  code="${resp: -3}"
  if (( rc != 0 )) || [[ ! "$code" =~ ^[0-9]{3}$ ]]; then
    do_log "FATAL no HTTP response from $SPL_HUB_URL$path (as $GCP_ACCOUNT): curl exit $rc"
    return 1
  fi
  # shellcheck disable=SC2034 # SPL_HUB_OP_STATUS: contract in the header above
  SPL_HUB_OP_STATUS="$code"
  # shellcheck disable=SC2034 # SPL_HUB_OP_BODY: contract in the header above
  SPL_HUB_OP_BODY="$(printf '%s' "${resp%???}")" # $(): no trailing newlines
  return 0
}

# spl_hub_operator_json <k1> <v1> [<k2> <v2> ...] — build a JSON object from
# string key/value pairs, each value JSON-escaped (jq --arg), skipping empty
# values. Used to compose the operator route body without hand-escaping.
spl_hub_operator_json() {
  local -a jqargs=() keys=()
  local i=1
  while (( $# )); do
    local k="$1" v="${2:-}"; shift 2 || shift
    [[ -n "$v" ]] || continue
    jqargs+=(--arg "k$i" "$k" --arg "v$i" "$v")
    keys+=("(.[\$k$i]=\$v$i)")
    i=$((i + 1))
  done
  local prog='{}'
  local part
  for part in "${keys[@]}"; do prog="$prog | $part"; done
  jq -cn "${jqargs[@]}" "$prog"
}
