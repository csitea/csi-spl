#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_gcp_dns_set_a REPLACES one name's Cloud DNS A rrset with one
#          IPv4 address, as the zone project's SA in a throwaway gcloud config
#          (SPL-6406).
#   1. a missing DNS_ZONE / DNS_ZONE_PROJECT / FQDN / IP -> refused (rc 2), no
#      gcloud call at all
#   2. a bad IP, TTL or DRY_RUN -> refused (rc 2), no gcloud call; so are a
#      leading-zero octet and an empty FQDN label, while 0 and 10.0.0.1 pass
#   3. no SA key for the project -> refused, no gcloud call (CONTROL: the
#      owner account and the shared config are never a fallback)
#   4. DRY_RUN unset (the default): the current rrset is read and printed with
#      the change; no create / update / delete call is made
#   5. DRY_RUN=0 on an rrset holding two IPs: ONE `record-sets update` with
#      --rrdatas=<IP> alone (a replace, never add / union / transaction), the
#      trailing dot added, --ttl, --account=<the SA> on every dns call, every
#      call in one private CLOUDSDK_CONFIG, removed afterwards
#   6. DRY_RUN=0 on an absent rrset: `record-sets create`; read back OK
#   7. CONTROL: the read-back differs from IP/TTL -> non-zero
#   8. the rrset already is IP/TTL -> no write, rc 0
#   9. GCP_SA_KEY_FILE names the key explicitly
# gcloud is a stub on PATH. No network, no GCP.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
ACTION="$PROJ_ROOT/src/bash/run/gcp-dns-set-a.func.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
command -v jq >/dev/null || { echo "SKIP: no jq"; exit 0; }
require_action "$ACTION"

SA=o-a-prd@o-a-prd.iam.gserviceaccount.com
mkdir -p "$T/home/.gcp/.o" "$T/stub" "$T/tmp" "$T/alt"
printf '{"type":"service_account","client_email":"%s"}\n' "$SA" >"$T/home/.gcp/.o/key-o-a-prd.json"
printf '{"type":"service_account","client_email":"alt-%s"}\n' "$SA" >"$T/alt/key.json"

# stub gcloud: logs "<CLOUDSDK_CONFIG>|<argv>"; the rrset lives in $STUB_RR
# ("<ttl> <ip,ip>" or empty); create / update write it unless STUB_DRIFT is set
cat >"$T/stub/gcloud" <<'EOF'
#!/usr/bin/env bash
echo "${CLOUDSDK_CONFIG-<unset>}|$*" >>"$STUB_LOG"
arg() { local a; for a in "${@:2}"; do [[ "$a" == "$1="* ]] && { echo "${a#*=}"; return; }; done; }
case "$*" in
  "auth activate-service-account"*)
    k=$(arg --key-file "$@"); [[ -f "$k" ]] || exit 1
    jq -r .client_email "$k" >"$CLOUDSDK_CONFIG/active" ;;
  "auth list"*) cat "$CLOUDSDK_CONFIG/active" 2>/dev/null ;;
  "dns record-sets list"*)
    read -r ttl ips <"$STUB_RR" || { echo '[]'; exit 0; }
    jq -cn --arg n "$(arg --name "$@")" --arg t "$ttl" --arg i "$ips" \
      '[{name:$n,type:"A",ttl:($t|tonumber),rrdatas:($i|split(","))}]' ;;
  "dns record-sets create"*|"dns record-sets update"*)
    [[ -n "${STUB_DRIFT:-}" ]] || echo "$(arg --ttl "$@") $(arg --rrdatas "$@")" >"$STUB_RR" ;;
  *) exit 3 ;;
esac
exit 0
EOF
chmod +x "$T/stub/gcloud"

# act [VAR=value ...] -> rc; output in $T/out, calls in $T/calls.log
act() {
  : >"$T/calls.log"
  env -u CLOUDSDK_CONFIG -u ACCOUNT -u GCP_ACCOUNT -u GCP_SA_KEY_FILE -u DRY_RUN -u TTL -u STUB_DRIFT \
    HOME="$T/home" TMPDIR="$T/tmp" PATH="$T/stub:$PATH" STUB_LOG="$T/calls.log" STUB_RR="$T/rr" \
    PROJ_PATH="$PROJ_ROOT" DNS_ZONE=example-com DNS_ZONE_PROJECT=o-a-prd FQDN=example.com IP=192.0.2.10 "$@" bash -c '
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/gcp-dns-set-a.func.sh; do source "$f"; done
    do_gcp_dns_set_a; rc=$?; echo "CFG_AFTER=${CLOUDSDK_CONFIG-<unset>}"; exit $rc' >"$T/out" 2>&1
}
writes() { grep -cE '\|dns record-sets (create|update|delete|transaction|import)' "$T/calls.log"; }
ncalls() { grep -c . "$T/calls.log"; }

# 1. missing inputs
for v in DNS_ZONE DNS_ZONE_PROJECT FQDN IP; do
  act "$v="; rc=$?
  [[ $rc -eq 2 ]] && grep -q "$v must be set" "$T/out" && [[ $(ncalls) -eq 0 ]] \
    && pass "$v empty -> refused (rc 2), no gcloud call" || fail "$v empty: rc=$rc calls=$(ncalls) $(cat "$T/out")"
done

# 2. bad values
for kv in IP=192.0.2.256 IP=192.0.2 IP=2001:db8::1 "IP=192.0.2.1 " TTL=0 TTL=abc DRY_RUN=2 "FQDN=a b.example.com"; do
  act "$kv"; rc=$?
  [[ $rc -eq 2 && $(ncalls) -eq 0 ]] && pass "'$kv' -> refused (rc 2), no gcloud call" || fail "'$kv': rc=$rc calls=$(ncalls) $(cat "$T/out")"
done

# 2b. a leading-zero octet or an empty FQDN label -> refused (SPL-7026)
for kv in IP=010.001.002.003 IP=1.02.3.4 FQDN=a..b. FQDN=.a.b.; do
  act "$kv"; rc=$?
  [[ $rc -eq 2 && $(ncalls) -eq 0 ]] && grep -q 'FATAL' "$T/out" \
    && pass "'$kv' -> refused (rc 2), no gcloud call" || fail "'$kv': rc=$rc calls=$(ncalls) $(cat "$T/out")"
done
# 2c. a lone 0 octet and an inner 0 still pass the input check (dry run, rc 0)
: >"$T/rr"
for kv in IP=0.0.0.0 IP=10.0.0.1; do
  act "$kv"; rc=$?
  [[ $rc -eq 0 ]] && grep -q "would change A example.com.: <none> -> 300 ${kv#IP=}" "$T/out" \
    && pass "'$kv' -> accepted (dry run, rc 0)" || fail "'$kv' refused: rc=$rc $(cat "$T/out")"
done

# 3. CONTROL: no key
act DNS_ZONE_PROJECT=o-b-prd; rc=$?
[[ $rc -ne 0 && $(ncalls) -eq 0 ]] && grep -q 'no SA key' "$T/out" \
  && pass "CONTROL: no SA key -> refused (rc $rc), no gcloud call" || fail "no key: rc=$rc calls=$(ncalls) $(cat "$T/out")"

# 4. dry run (the default)
echo "3600 192.0.2.1,192.0.2.2" >"$T/rr"
act; rc=$?
[[ $rc -eq 0 && $(writes) -eq 0 ]] && pass "DRY_RUN default: rc 0, no write call" || fail "dry run: rc=$rc writes=$(writes) $(cat "$T/out")"
grep -q 'current A example.com.: 3600 192.0.2.1,192.0.2.2' "$T/out" && grep -q 'would change A example.com.: 3600 192.0.2.1,192.0.2.2 -> 300 192.0.2.10' "$T/out" \
  && pass "dry run prints the current rrset and the exact change" || fail "dry run output: $(cat "$T/out")"
[[ "$(cat "$T/rr")" == "3600 192.0.2.1,192.0.2.2" ]] && pass "dry run left the rrset as it was" || fail "dry run changed the rrset"

# 5. replace
act DRY_RUN=0 TTL=600; rc=$?
up=$(grep '|dns record-sets update' "$T/calls.log")
[[ $rc -eq 0 && $(writes) -eq 1 && -n "$up" ]] && pass "DRY_RUN=0: exactly one write, a record-sets update" || fail "replace: rc=$rc writes=$(writes) $(cat "$T/calls.log")"
[[ "$up" == *" example.com. "* && "$up" == *" --rrdatas=192.0.2.10 "* && "$up" == *" --ttl=600 "* && "$up" == *" --type=A "* ]] \
  && pass "the update carries the FQDN with its dot, --rrdatas=<IP> alone, --ttl, --type=A" || fail "update args: $up"
[[ $(grep -c '|dns ' "$T/calls.log") -eq $(grep -c "|dns .*--account=$SA" "$T/calls.log") && $(grep -c '|dns ' "$T/calls.log") -eq 3 ]] \
  && pass "every dns call (read, update, read-back) carries --account=<the SA>" || fail "--account: $(cat "$T/calls.log")"
cfgs=$(cut -d'|' -f1 "$T/calls.log" | sort -u)
[[ $(grep -c . <<<"$cfgs") -eq 1 && "$cfgs" == "$T/tmp/"* && ! -e "$cfgs" ]] && grep -q 'CFG_AFTER=<unset>' "$T/out" \
  && pass "every call in one private CLOUDSDK_CONFIG under TMPDIR, removed and unset afterwards" || fail "config: '$cfgs' $(grep CFG_AFTER "$T/out")"
[[ "$(cat "$T/rr")" == "600 192.0.2.10" ]] && grep -q 'OK A example.com.: 3600 192.0.2.1,192.0.2.2 -> 600 192.0.2.10' "$T/out" \
  && pass "the rrset now holds only IP at TTL, read back" || fail "after replace: $(cat "$T/rr") $(cat "$T/out")"

# 6. absent rrset -> create
: >"$T/rr"
act DRY_RUN=0 FQDN=www.example.com.; rc=$?
[[ $rc -eq 0 && $(grep -c '|dns record-sets create www.example.com. ' "$T/calls.log") -eq 1 && $(writes) -eq 1 ]] \
  && pass "absent rrset -> one record-sets create; a given trailing dot kept single" || fail "create: rc=$rc $(cat "$T/calls.log")"

# 7. CONTROL: read-back mismatch
echo "300 192.0.2.1" >"$T/rr"
act DRY_RUN=0 STUB_DRIFT=1; rc=$?
[[ $rc -ne 0 ]] && grep -q "read-back of A example.com. is '300 192.0.2.1', want '300 192.0.2.10'" "$T/out" \
  && pass "CONTROL: read-back differs -> rc $rc" || fail "mismatch: rc=$rc $(cat "$T/out")"

# 8. already equal
echo "300 192.0.2.10" >"$T/rr"
act DRY_RUN=0; rc=$?
[[ $rc -eq 0 && $(writes) -eq 0 ]] && grep -q 'nothing to change' "$T/out" \
  && pass "rrset already IP/TTL -> rc 0, no write" || fail "equal: rc=$rc writes=$(writes) $(cat "$T/out")"

# 9. explicit key
act GCP_SA_KEY_FILE="$T/alt/key.json" DNS_ZONE_PROJECT=o-b-prd; rc=$?
[[ $rc -eq 0 ]] && grep -q "|dns record-sets list .*--account=alt-$SA" "$T/calls.log" \
  && pass "GCP_SA_KEY_FILE names the key; its SA is pinned" || fail "explicit key: rc=$rc $(cat "$T/calls.log")"

[[ $fails -eq 0 ]] && echo "ALL PASS" || echo "$fails FAILED"
exit $(( fails > 0 ))
