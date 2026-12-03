#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: public DNS writes go through Gandi LiveDNS (007 T014 follow-up).
#   1. bash -n on the gandi lib + actions
#   2. no product domain literal, no shop leftovers, no GCP NS in @example
#   3. _gandi_domain: DOMAIN env, else cnf env.dns.BASE_DOMAIN; empty fails
#   4. set-nameservers (option A, 2026-09-18): dry-run without CONFIRM; with
#      CONFIRM=yes PUTs ns-cloud-* targets; refuses fewer than two NS
#   5. set-dns-record refuses apex @ A; dry-runs * A; CONFIRM=yes PUTs * A
#   6. _gandi_api keeps the token off curl's argv (a -K config file, 0600,
#      removed after). CONTROL: the fake curl sees it in the -K file
#   7. www on a domain that is not the base domain (SPL-7153): base-domain www
#      refused with and without GANDI_ALLOW_WWW_DOMAIN; another domain's www
#      refused without it, allowed with it; @ refused everywhere; a www A on a
#      CNAME is refused and names the delete op; delete and restore dry-run by
#      default, call the right method/path with CONFIRM=yes, save the
#      before-state (no token in it); the restore payload is the rollback
#   7b. R7 regressions: case / trailing dots normalised before every compare
#      (W1), www under the base domain refused (N1), a non-array GET fails
#      the clash check closed (W2), a rollback needs string rrset_values (W3)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

LIB="$PROJ_ROOT/lib/bash/funcs/gandi-api.func.sh"
SET_NS="$PROJ_ROOT/src/bash/run/gandi-set-nameservers.func.sh"
SET_RR="$PROJ_ROOT/src/bash/run/gandi-set-dns-record.func.sh"
GET_NS="$PROJ_ROOT/src/bash/run/gandi-get-nameservers.func.sh"
LIST_RR="$PROJ_ROOT/src/bash/run/gandi-list-dns-records.func.sh"
LIST_DOM="$PROJ_ROOT/src/bash/run/gandi-list-domains.func.sh"
CHECK="$PROJ_ROOT/src/bash/run/gandi-check-creds.func.sh"
DEL_RR="$PROJ_ROOT/src/bash/run/gandi-delete-dns-record.func.sh"
RST_RR="$PROJ_ROOT/src/bash/run/gandi-restore-dns-record.func.sh"
CNF_ALL="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"

for f in "$LIB" "$SET_NS" "$SET_RR" "$GET_NS" "$LIST_RR" "$LIST_DOM" "$CHECK" "$DEL_RR" "$RST_RR"; do
  [[ -f "$f" ]] || { echo "FAIL: not found: $f"; exit 1; }
  bash -n "$f" && pass "bash -n $(basename "$f")" || fail "bash -n $(basename "$f")"
done

grep -qiE 'wordpress|recaptcha|brevo|improvmx|stripe' "$PROJ_ROOT"/src/bash/run/gandi-*.func.sh "$LIB" \
  && fail "gandi actions still carry shop entities" || pass "gandi actions have no shop entities"

dom=$(yq -r '.env.dns.BASE_DOMAIN // ""' "$CNF_ALL")
[[ -n "$dom" && "$dom" != null && "$dom" == *.* ]] || { echo "FAIL: missing env.dns.BASE_DOMAIN in $CNF_ALL"; exit 1; }
for banned in "$dom" 'ns-cloud-e1.googledomains.com'; do
  if grep -nF "$banned" "$LIB" "$PROJ_ROOT"/src/bash/run/gandi-*.func.sh; then
    fail "banned token in gandi sources: $banned"
  else
    pass "no cnf-domain/GCP-NS literal in gandi sources ($banned sourced, not hardcoded as product domain)"
  fi
done
grep -q 'refusing GCP Cloud DNS' "$SET_NS" \
  && fail "gandi-set-nameservers still refuses the Cloud DNS NS (option A lifted it)" \
  || pass "gandi-set-nameservers no longer refuses ns-cloud-* (option A)"

want=$(yq -r '.env.dns.BASE_DOMAIN // ""' "$CNF_ALL")
[[ -n "$want" && "$want" == *.* ]] || { fail "could not read env.dns.BASE_DOMAIN from cnf"; want=""; }
got=$(
  APP_PATH="$APP_ROOT" bash -c '
    do_log(){ echo "$*" >&2; }
    source "'"$LIB"'"
    _gandi_domain
  '
)
if [[ -n "$want" && "$got" == "$want" ]]; then
  pass "_gandi_domain returns cnf env.dns.BASE_DOMAIN"
else
  fail "_gandi_domain returned '${got:-<empty>}'"
fi

got=$(
  APP_PATH="$APP_ROOT" DOMAIN=override.example.test bash -c '
    do_log(){ echo "$*" >&2; }
    source "'"$LIB"'"
    _gandi_domain
  '
)
[[ "$got" == "override.example.test" ]] && pass "DOMAIN env overrides cnf" \
  || fail "DOMAIN override got '${got:-<empty>}'"

tmp=$(mktemp -d)
mkdir -p "$tmp/csi-spl-cnf/csi-spl"
printf 'env:\n  dns:\n    BASE_DOMAIN: ""\n' >"$tmp/csi-spl-cnf/csi-spl/all.env.yaml"
printf 'env:\n  ORG: csi\n  dns:\n    env_subdomain: dev\n' >"$tmp/csi-spl-cnf/csi-spl/dev.env.yaml"
if APP_PATH="$tmp" bash -c '
    do_log(){ echo "$*" >&2; }
    source "'"$LIB"'"
    _gandi_domain
  ' >/dev/null 2>&1; then
  fail "empty BASE_DOMAIN was accepted"
else
  pass "empty BASE_DOMAIN is an error"
fi

printf 'env:\n  dns:\n    BASE_DOMAIN: example.test\n' >"$tmp/csi-spl-cnf/csi-spl/all.env.yaml"

run_gandi() {
  local api_log="$1" fn="$2"; shift 2
  env APP_PATH="$tmp" HOME="$tmp" ORG=csi GANDI_PAT=tok GANDI_TOKEN="" API_LOG="$api_log" \
      LIB="$LIB" SET_NS="$SET_NS" SET_RR="$SET_RR" DEL_RR="$DEL_RR" RST_RR="$RST_RR" \
      GANDI_FN="$fn" "$@" \
  bash -c '
    do_log(){ echo "$*"; }
    source "$LIB"
    source "$SET_RR"
    source "$SET_NS"
    source "$DEL_RR"
    source "$RST_RR"
    _gandi_api(){
      echo "API $*" >> "$API_LOG"
      [[ -n "${3:-}" ]] && printf "%s\n" "$3" > "$API_LOG.body"
      if [[ "$1" == GET ]]; then printf "%s" "${STUB_GET:-[]}"; else echo "[]"; fi
    }
    "$GANDI_FN"
  '
}

api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_nameservers \
      NAMESERVERS=ns-cloud-x1.googledomains.com,ns-cloud-x2.googledomains.com 2>&1) || true
if echo "$out" | grep 'dry-run' >/dev/null && [[ ! -s "$api" ]]; then
  pass "set-nameservers dry-runs without CONFIRM and does not call the API"
else
  fail "set-nameservers without CONFIRM called the API or did not dry-run (out=$out api=$(cat "$api"))"
fi

api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_nameservers CONFIRM=yes \
      NAMESERVERS='ns-cloud-x1.googledomains.com, ns-cloud-x2.googledomains.com' 2>&1) || true
if grep -q 'PUT /domain/domains/.*/nameservers {"nameservers":\["ns-cloud-x1.googledomains.com","ns-cloud-x2.googledomains.com"\]}' "$api"; then
  pass "set-nameservers CONFIRM=yes PUTs the trimmed ns-cloud-* list (option A)"
else
  fail "set-nameservers CONFIRM=yes did not PUT the expected payload (out=$out api=$(cat "$api"))"
fi

api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_nameservers CONFIRM=yes NAMESERVERS=ns-cloud-x1.googledomains.com 2>&1); rc=$?
if [[ $rc -ne 0 && ! -s "$api" ]] && echo "$out" | grep 'at least two' >/dev/null; then
  pass "control: a single name server is refused before any API call"
else
  fail "control: single NS rc=$rc out=$out api=$(cat "$api")"
fi

api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_dns_record CONFIRM=yes \
      RRSET_NAME=@ RRSET_TYPE=A RRSET_VALUES=192.0.2.10 2>&1) || true
if echo "$out" | grep 'refusing to change' >/dev/null && [[ ! -s "$api" ]]; then
  pass "set-dns-record refuses apex @ A (Gandi parking)"
else
  fail "set-dns-record allowed apex @ A (out=$out)"
fi

api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_dns_record \
      RRSET_NAME='*' RRSET_TYPE=A RRSET_VALUES=192.0.2.10 2>&1) || true
if echo "$out" | grep 'dry-run' >/dev/null && [[ ! -s "$api" ]]; then
  pass "set-dns-record dry-runs * A without CONFIRM=yes"
else
  fail "set-dns-record * A dry-run leaked an API call (out=$out)"
fi

api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_dns_record CONFIRM=yes \
      RRSET_NAME='*' RRSET_TYPE=A RRSET_VALUES=192.0.2.10 2>&1) || true
if grep -q 'API PUT /livedns/domains/example.test/records/\*/A' "$api"; then
  pass "CONFIRM=yes set-dns-record * A calls LiveDNS PUT"
else
  fail "CONFIRM=yes did not PUT * A (api=$(cat "$api") out=$out)"
fi

# --- 7. www on a domain that is not the base domain (SPL-7153) ------------------
# the cnf base domain of this fixture is example.test; the other one example.net
OTHER=example.net
expect_refused() {
  local label="$1"; shift
  local api out rc
  api=$(mktemp)
  out=$(run_gandi "$api" "$@" 2>&1); rc=$?
  if [[ $rc -ne 0 && ! -s "$api" ]] && echo "$out" | grep 'refusing' >/dev/null; then
    pass "$label"
  else
    fail "$label (rc=$rc out=$out api=$(cat "$api"))"
  fi
  rm -f "$api" "$api.body"
}
expect_refused "set: base-domain www A refused without the allow" \
  do_gandi_set_dns_record CONFIRM=yes RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10
expect_refused "set: base-domain www A refused even with GANDI_ALLOW_WWW_DOMAIN=<base>" \
  do_gandi_set_dns_record CONFIRM=yes GANDI_ALLOW_WWW_DOMAIN=example.test \
  RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10
expect_refused "set: base-domain www CNAME refused with the allow (explicit DOMAIN=<base>)" \
  do_gandi_set_dns_record CONFIRM=yes DOMAIN=example.test GANDI_ALLOW_WWW_DOMAIN=example.test \
  RRSET_NAME=www RRSET_TYPE=CNAME RRSET_VALUES=target.example.com.
expect_refused "set: other-domain www A refused without the allow" \
  do_gandi_set_dns_record CONFIRM=yes DOMAIN=$OTHER RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10
expect_refused "set: other-domain www A refused when the allow names another domain" \
  do_gandi_set_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=example.com \
  RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10
expect_refused "set: @ A refused on another domain even with the allow" \
  do_gandi_set_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
  RRSET_NAME=@ RRSET_TYPE=A RRSET_VALUES=192.0.2.10

api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10 2>&1); rc=$?
if [[ $rc -eq 0 ]] && grep -qx "API PUT /livedns/domains/$OTHER/records/www/A .*" "$api" &&
   [[ "$(jq -c . "$api.body")" == '{"rrset_ttl":300,"rrset_values":["192.0.2.10"]}' ]]; then
  pass "set: other-domain www A with the allow PUTs records/www/A"
else
  fail "set: other-domain www A with the allow (rc=$rc out=$out api=$(cat "$api"))"
fi
rm -f "$api" "$api.body"

WWW_CNAME='[{"rrset_name":"www","rrset_type":"CNAME","rrset_ttl":10800,"rrset_values":["webredir.example.com."]}]'
api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_dns_record DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      STUB_GET="$WWW_CNAME" RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10 2>&1); rc=$?
if [[ $rc -ne 0 ]] && echo "$out" | grep 'holds CNAME' >/dev/null &&
   echo "$out" | grep 'RRSET_TYPE=CNAME ./run -a do_gandi_delete_dns_record' >/dev/null &&
   ! grep -v '^API GET ' "$api" >/dev/null; then
  pass "set: www A on a name holding a CNAME is refused in the dry run and names the delete op"
else
  fail "set: www A over a CNAME (rc=$rc out=$out api=$(cat "$api"))"
fi
rm -f "$api" "$api.body"

# delete: dry run by default (GET only), saves the before-state, then DELETE with CONFIRM=yes
rbdir="$tmp/rollback"
api=$(mktemp)
out=$(run_gandi "$api" do_gandi_delete_dns_record DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      GANDI_ROLLBACK_DIR="$rbdir" STUB_GET="$WWW_CNAME" RRSET_NAME=www RRSET_TYPE=CNAME 2>&1); rc=$?
saved=$(sed -n 's/.*before-state of .* saved: //p' <<<"$out")
if [[ $rc -eq 0 ]] && echo "$out" | grep 'dry-run' >/dev/null &&
   [[ "$(cat "$api")" == "API GET /livedns/domains/$OTHER/records/www" ]]; then
  pass "delete: dry run by default, only the before-state GET"
else
  fail "delete dry run (rc=$rc out=$out api=$(cat "$api"))"
fi
if [[ -n "$saved" && -f "$saved" && "$saved" == "$rbdir"/* ]] &&
   [[ "$(jq -c . "$saved")" == "$(jq -c . <<<"$WWW_CNAME")" ]] && ! grep -q tok "$saved"; then
  pass "delete: the before-state JSON is saved to the printed path, no token in it"
else
  fail "delete: before-state file '${saved:-<none>}' ($(cat "$saved" 2>/dev/null))"
fi
rm -f "$api" "$api.body"

api=$(mktemp)
out=$(run_gandi "$api" do_gandi_delete_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      GANDI_ROLLBACK_DIR="$rbdir" STUB_GET="$WWW_CNAME" RRSET_NAME=www RRSET_TYPE=cname 2>&1); rc=$?
if [[ $rc -eq 0 ]] && grep -qx "API DELETE /livedns/domains/$OTHER/records/www/CNAME" "$api"; then
  pass "delete: CONFIRM=yes calls DELETE records/www/CNAME"
else
  fail "delete CONFIRM=yes (rc=$rc out=$out api=$(cat "$api"))"
fi
rm -f "$api" "$api.body"

expect_refused "delete: base-domain www CNAME refused even with the allow" \
  do_gandi_delete_dns_record CONFIRM=yes GANDI_ALLOW_WWW_DOMAIN=example.test \
  STUB_GET="$WWW_CNAME" RRSET_NAME=www RRSET_TYPE=CNAME
expect_refused "delete: other-domain www CNAME refused without the allow" \
  do_gandi_delete_dns_record CONFIRM=yes DOMAIN=$OTHER STUB_GET="$WWW_CNAME" RRSET_NAME=www RRSET_TYPE=CNAME
expect_refused "delete: @ A refused" \
  do_gandi_delete_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER RRSET_NAME=@ RRSET_TYPE=A

# restore: from the saved file; dry run by default; CONFIRM=yes PUTs the rollback
WWW_A='[{"rrset_name":"www","rrset_type":"A","rrset_ttl":300,"rrset_values":["192.0.2.10"]}]'
api=$(mktemp)
out=$(run_gandi "$api" do_gandi_restore_dns_record DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      GANDI_ROLLBACK_DIR="$rbdir" STUB_GET="$WWW_A" RRSET_NAME=www ROLLBACK_JSON="$saved" 2>&1); rc=$?
if [[ $rc -eq 0 ]] && echo "$out" | grep 'dry-run' >/dev/null &&
   [[ "$(cat "$api")" == "API GET /livedns/domains/$OTHER/records/www" ]]; then
  pass "restore: dry run by default, only the before-state GET"
else
  fail "restore dry run (rc=$rc out=$out api=$(cat "$api"))"
fi
rm -f "$api" "$api.body"

api=$(mktemp)
out=$(run_gandi "$api" do_gandi_restore_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      GANDI_ROLLBACK_DIR="$rbdir" STUB_GET="$WWW_A" RRSET_NAME=www ROLLBACK_JSON="$saved" 2>&1); rc=$?
want_items=$(jq -c '[.[] | {rrset_type, rrset_ttl, rrset_values}]' <<<"$WWW_CNAME")
got_items=$(jq -c '[.items[] | {rrset_type, rrset_ttl, rrset_values}]' "$api.body" 2>/dev/null)
if [[ $rc -eq 0 ]] && grep -qx "API PUT /livedns/domains/$OTHER/records/www .*" "$api" &&
   [[ -n "$got_items" && "$got_items" == "$want_items" ]]; then
  pass "restore: CONFIRM=yes PUTs records/www with the rollback's rrsets"
else
  fail "restore CONFIRM=yes (rc=$rc want=$want_items got=${got_items:-<none>} api=$(cat "$api"))"
fi
rm -f "$api" "$api.body"

expect_refused "restore: base-domain www refused even with the allow" \
  do_gandi_restore_dns_record CONFIRM=yes GANDI_ALLOW_WWW_DOMAIN=example.test RRSET_NAME=www \
  ROLLBACK_JSON="$WWW_CNAME"
expect_refused "restore: other-domain www refused without the allow" \
  do_gandi_restore_dns_record CONFIRM=yes DOMAIN=$OTHER RRSET_NAME=www ROLLBACK_JSON="$WWW_CNAME"
expect_refused "restore: @ refused" \
  do_gandi_restore_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER RRSET_NAME=@ \
  ROLLBACK_JSON='[{"rrset_name":"@","rrset_type":"A","rrset_ttl":300,"rrset_values":["192.0.2.10"]}]'
api=$(mktemp)
out=$(run_gandi "$api" do_gandi_restore_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      RRSET_NAME=www ROLLBACK_JSON='[]' 2>&1); rc=$?
[[ $rc -ne 0 && ! -s "$api" ]] && pass "restore: an empty rollback is refused before any API call" ||
  fail "restore empty rollback (rc=$rc out=$out api=$(cat "$api"))"
rm -f "$api" "$api.body"

# --- 7b. R7 send-back regressions (a-362 W1-W3, N1, N3) ----------------------------
# W1: case and trailing dots never slip past the guard
expect_refused "W1: RRSET_NAME=WWW on the base domain refused" \
  do_gandi_set_dns_record CONFIRM=yes RRSET_NAME=WWW RRSET_TYPE=A RRSET_VALUES=192.0.2.10
expect_refused "W1: RRSET_NAME=www. on the base domain refused" \
  do_gandi_set_dns_record CONFIRM=yes RRSET_NAME=www. RRSET_TYPE=A RRSET_VALUES=192.0.2.10
expect_refused "W1: DOMAIN=EXAMPLE.TEST + same allow refused (base domain, other case)" \
  do_gandi_set_dns_record CONFIRM=yes DOMAIN=EXAMPLE.TEST GANDI_ALLOW_WWW_DOMAIN=EXAMPLE.TEST \
  RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10
expect_refused "W1: DOMAIN=example.test. + same allow refused (base domain, trailing dot)" \
  do_gandi_set_dns_record CONFIRM=yes DOMAIN=example.test. GANDI_ALLOW_WWW_DOMAIN=example.test. \
  RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10
expect_refused "W1: delete Www CNAME on the base domain refused" \
  do_gandi_delete_dns_record CONFIRM=yes STUB_GET="$WWW_CNAME" RRSET_NAME=Www RRSET_TYPE=CNAME
expect_refused "W1: delete on DOMAIN=EXAMPLE.TEST. + same allow refused" \
  do_gandi_delete_dns_record CONFIRM=yes DOMAIN=EXAMPLE.TEST. GANDI_ALLOW_WWW_DOMAIN=EXAMPLE.TEST. \
  STUB_GET="$WWW_CNAME" RRSET_NAME=www RRSET_TYPE=CNAME
expect_refused "W1: restore WWW. on the base domain refused" \
  do_gandi_restore_dns_record CONFIRM=yes GANDI_ALLOW_WWW_DOMAIN=example.test RRSET_NAME=WWW. \
  ROLLBACK_JSON="$WWW_CNAME"
expect_refused "N1: www under the base domain (sub.example.test) refused even with the allow" \
  do_gandi_set_dns_record CONFIRM=yes DOMAIN=sub.example.test GANDI_ALLOW_WWW_DOMAIN=sub.example.test \
  RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10
api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_dns_record CONFIRM=yes DOMAIN=Example.NET. GANDI_ALLOW_WWW_DOMAIN=example.net \
      RRSET_NAME=WWW. RRSET_TYPE=a RRSET_VALUES=192.0.2.10 2>&1); rc=$?
if [[ $rc -eq 0 ]] && grep -qx "API PUT /livedns/domains/$OTHER/records/www/A .*" "$api"; then
  pass "W1: a mixed-case, dotted other domain with the allow is normalised: PUTs records/www/A"
else
  fail "W1: normalised other-domain upsert (rc=$rc out=$out api=$(cat "$api"))"
fi
rm -f "$api" "$api.body"
api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_dns_record DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      STUB_GET="$WWW_CNAME" RRSET_NAME=WWW RRSET_TYPE=A RRSET_VALUES=192.0.2.10 2>&1); rc=$?
if [[ $rc -ne 0 ]] && echo "$out" | grep 'holds CNAME' >/dev/null && ! grep -v '^API GET ' "$api" >/dev/null; then
  pass "W1: RRSET_NAME=WWW still runs the CNAME clash check"
else
  fail "W1: WWW skipped the CNAME clash check (rc=$rc out=$out api=$(cat "$api"))"
fi
rm -f "$api" "$api.body"

# W2: a non-array GET (an API error body) fails closed
api=$(mktemp)
out=$(run_gandi "$api" do_gandi_set_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      STUB_GET='{"code":403,"message":"Forbidden"}' RRSET_NAME=www RRSET_TYPE=A RRSET_VALUES=192.0.2.10 2>&1); rc=$?
if [[ $rc -ne 0 ]] && echo "$out" | grep 'cannot be ruled out' >/dev/null && ! grep -v '^API GET ' "$api" >/dev/null; then
  pass "W2: the www clash check refuses on a non-array GET, no write"
else
  fail "W2: clash check failed open (rc=$rc out=$out api=$(cat "$api"))"
fi
rm -f "$api" "$api.body"

# W3: a rollback without non-empty string rrset_values is refused before any API call
for bad in '[{"rrset_name":"www","rrset_type":"A"}]' \
           '[{"rrset_name":"www","rrset_type":"A","rrset_values":[]}]' \
           '[{"rrset_name":"www","rrset_type":"A","rrset_values":[1]}]' \
           '[{"rrset_name":"mail","rrset_type":"A","rrset_values":["192.0.2.10"]}]'; do
  api=$(mktemp)
  out=$(run_gandi "$api" do_gandi_restore_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
        RRSET_NAME=www ROLLBACK_JSON="$bad" 2>&1); rc=$?
  [[ $rc -ne 0 && ! -s "$api" ]] && pass "W3: rollback refused: $bad" || fail "W3: rollback accepted: $bad (rc=$rc api=$(cat "$api"))"
  rm -f "$api" "$api.body"
done
api=$(mktemp)
out=$(run_gandi "$api" do_gandi_restore_dns_record CONFIRM=yes DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      GANDI_ROLLBACK_DIR="$rbdir" RRSET_NAME=www \
      ROLLBACK_JSON='[{"rrset_name":"WWW.","rrset_type":"a","rrset_ttl":300,"rrset_values":["192.0.2.10"]}]' 2>&1); rc=$?
if [[ $rc -eq 0 ]] && [[ "$(jq -c . "$api.body")" == '{"items":[{"rrset_type":"A","rrset_values":["192.0.2.10"],"rrset_ttl":300}]}' ]]; then
  pass "W3: rollback names compare normalised; types are sent upper case"
else
  fail "W3: normalised rollback (rc=$rc out=$out body=$(cat "$api.body" 2>/dev/null))"
fi
rm -f "$api" "$api.body"

# N3: the saved before-state is 0600 in a 0700 dir; the rollback hint is complete
[[ "$(stat -c %a "$saved")" == 600 && "$(stat -c %a "$rbdir")" == 700 ]] &&
  pass "N3: before-state file 0600, dir 0700" || fail "N3: modes $(stat -c %a "$saved") $(stat -c %a "$rbdir")"
api=$(mktemp)
out=$(run_gandi "$api" do_gandi_delete_dns_record DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER \
      GANDI_ROLLBACK_DIR="$rbdir" STUB_GET="$WWW_CNAME" RRSET_NAME=www RRSET_TYPE=CNAME 2>&1) || true
echo "$out" | grep -E "Rollback: DOMAIN=$OTHER GANDI_ALLOW_WWW_DOMAIN=$OTHER RRSET_NAME=www ROLLBACK_JSON=/.* ./run -a do_gandi_restore_dns_record" >/dev/null &&
  pass "N3: the dry-run rollback hint names DOMAIN, the allow and RRSET_NAME" || fail "N3: rollback hint: $out"
rm -f "$api" "$api.body"

# --- 6. the token never rides curl argv (B16) -------------------------------------
FAKE_TOK='fake-tok-B16-not-real'
mkdir -p "$tmp/stub"
cat >"$tmp/stub/curl" <<'SH'
#!/bin/sh
echo "ARGV $*" >>"$API_LOG"
while [ $# -gt 0 ]; do
  if [ "$1" = "-K" ]; then echo "KFILE $(stat -c %a "$2") $(cat "$2")" >>"$API_LOG"; echo "$2" >>"$API_LOG.kpath"; fi
  shift
done
echo '[]'
SH
chmod +x "$tmp/stub/curl"
api=$(mktemp)
env APP_PATH="$tmp" HOME="$tmp" ORG=csi GANDI_PAT="$FAKE_TOK" API_LOG="$api" LIB="$LIB" PATH="$tmp/stub:$PATH" \
  bash -c 'do_log(){ echo "$*"; }; source "$LIB"; _gandi_api PUT /livedns/x "{\"a\":1}"' >/dev/null 2>&1
grep -q '^ARGV .*-X PUT' "$api" && pass "_gandi_api calls curl with the method" || fail "_gandi_api argv: $(cat "$api")"
grep '^ARGV' "$api" | grep -F "$FAKE_TOK" >/dev/null && fail "_gandi_api puts the token on curl argv" ||
  pass "_gandi_api keeps the token off curl argv"
grep -qF "KFILE 600 header = \"Authorization: Bearer $FAKE_TOK\"" "$api" &&
  pass "CONTROL: the token reaches curl through a 0600 -K file" || fail "-K file: $(cat "$api")"
kp=$(cat "$api.kpath" 2>/dev/null)
[[ -n "$kp" && ! -e "$kp" ]] && pass "the -K file is removed after the call" || fail "-K file left behind: ${kp:-<none>}"
rm -f "$api.kpath"

rm -rf "$tmp"
rm -f "$api"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
