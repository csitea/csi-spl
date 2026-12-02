#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_tenant_member_role_remove REMOVES one extra role from a
#          member's role set and keeps the primary role (SPL-7041). gcloud and
#          psql are stubbed.
#   1. DRY_RUN (the default) prints the one row it would delete and calls no
#      cloud; legacy owner maps to biz_owner.
#   2. bad input is refused before any gcloud or psql call, including a value
#      that would splice into SQL if it were interpolated.
#   3. DRY_RUN=0 with no project SA key never reaches psql.
#   4. DRY_RUN=0 runs as the env SA, one transaction: it refuses a non-member,
#      the primary role and a role not held (each ROLLBACK), DELETEs from
#      tenant_member_roles only, commits only when exactly one row went
#      (count(*) = 1, else ROLLBACK), and never writes tenant_memberships.
#      Values are -v, not text in the SQL.
#      RED CONTROL: the sibling do_spl_tenant_member_role_add (it INSERTs)
#      run under the same stubs fails that same SQL check.
#   5. the runner reports removed with the read-back, and refuses a
#      non-member, the primary, a role not held, a delete count other than
#      one, an empty read-back, a set that still holds the role and a psql
#      error.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v yq >/dev/null || { echo "FAIL: no yq"; exit 1; }

DEV_SA=csi-spl-dev@csi-spl-dev.iam.gserviceaccount.com
DSN_PW="pw$RANDOM$RANDOM"
mkdir -p "$T/home/.gcp/.csi" "$T/stub" "$T/state"
printf '{"type":"service_account","client_email":"%s"}\n' "$DEV_SA" >"$T/home/.gcp/.csi/key-csi-spl-dev.json"

cat >"$T/stub/gcloud" <<EOF
#!/usr/bin/env bash
echo "\${CLOUDSDK_CONFIG-<unset>}|\$*" >>"\$STUB_LOG"
case "\$*" in
  "auth activate-service-account"*) for a; do [[ "\$a" == --key-file=* ]] && jq -r .client_email "\${a#*=}" >"\$CLOUDSDK_CONFIG/active"; done ;;
  "auth list"*) cat "\$CLOUDSDK_CONFIG/active" 2>/dev/null ;;
  "auth print-access-token"*) echo tok ;;
  "secrets versions access"*) echo "postgres://spool_hub:$DSN_PW@/spool?host=/cloudsql/p:r:i" ;;
esac
exit 0
EOF
cat >"$T/stub/psql" <<'EOF'
#!/usr/bin/env bash
printf 'psql' >>"$STUB_LOG"; printf ' [%s]' "$@" >>"$STUB_LOG"; echo >>"$STUB_LOG"
[[ -t 0 ]] || cat >>"$T_STDIN"
if [[ -n "${STUB_PSQL_OUT+x}" ]]; then
  printf '%s\n' "$STUB_PSQL_OUT"
else
  printf '%s\n' 'removed | example-ws | HUM-4 | biz_owner' 'set | example-ws | HUM-4 | developer | developer'
fi
exit "${STUB_PSQL_RC:-0}"
EOF
for b in cloud-sql-proxy docker; do
  printf '#!/bin/sh\necho "%s $*" >>"$STUB_LOG"\nexit 1\n' "$b" >"$T/stub/$b"
done
chmod +x "$T/stub/"*

in_orc() {
  local snip="$1"; shift
  : >"$T/calls.log"; : >"$T/stdin"
  env -u CLOUDSDK_CONFIG -u ACCOUNT -u GCP_ACCOUNT -u DRY_RUN -u HUMAN_ID -u FROM_ROLE \
    -u TENANT_ID -u MEMBER_ROLE -u STUB_PSQL_OUT -u STUB_PSQL_RC \
    HOME="$T/home" PATH="$T/stub:$PATH" STUB_LOG="$T/calls.log" T_STDIN="$T/stdin" \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state" \
    ENV=dev SNIPPET="$snip" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    spl_sql_proxy_start() { SPL_PROXY_PORT=1; echo "proxy-start as $GCP_ACCOUNT" >>"$STUB_LOG"; }
    spl_sql_proxy_stop() { echo proxy-stop >>"$STUB_LOG"; }
    eval "$SNIPPET"' >"$T/out" 2>&1 </dev/null
}

FUNC="$PROJ_ROOT/src/bash/run/spl-tenant-member-role-remove.func.sh"
bash -n "$FUNC" && pass "0. action parses" || fail "0. action syntax"
sqlbody=$(awk 'index($0, "<<'\''SQL'\''") {p=1; next} $0=="SQL" {p=0} p' "$FUNC")
[[ -n "$sqlbody" ]] && ! grep -q '\$' <<<"$sqlbody" \
  && pass "0. the SQL heredoc has no shell expansion" \
  || fail "0. the SQL heredoc is empty or expanded by the shell"

# --- 1. DRY_RUN plan, no cloud ------------------------------------------------
in_orc 'do_spl_tenant_member_role_remove' TENANT_ID=example-ws HUMAN_ID=HUM-4 MEMBER_ROLE=owner; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] \
  && grep -q 'DRY_RUN would delete the one tenant_member_roles row (example-ws, HUM-4, biz_owner)' "$T/out" \
  && grep -q 'primary role kept). Re-run with DRY_RUN=0' "$T/out" \
  && pass "1. DRY_RUN (default): the one row, legacy owner->biz_owner, no cloud" \
  || fail "1. dry: rc=$rc $(cat "$T/out") $(cat "$T/calls.log")"

# --- 2. bad input, before any call --------------------------------------------
refuse() {
  local label="$1"; shift
  in_orc 'do_spl_tenant_member_role_remove' "$@"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls.log" ]] && pass "2. $label refused before any call" || fail "2. $label: rc=$rc $(cat "$T/out") $(cat "$T/calls.log")"
}
refuse "missing TENANT_ID" HUMAN_ID=HUM-4 MEMBER_ROLE=biz_owner DRY_RUN=0
refuse "bad tenant slug" TENANT_ID=T_1 HUMAN_ID=HUM-4 MEMBER_ROLE=biz_owner DRY_RUN=0
refuse "missing HUMAN_ID" TENANT_ID=example-ws MEMBER_ROLE=biz_owner DRY_RUN=0
refuse "lower-case HUMAN_ID" TENANT_ID=example-ws HUMAN_ID=hum-4 MEMBER_ROLE=biz_owner DRY_RUN=0
refuse "injected HUMAN_ID" TENANT_ID=example-ws "HUMAN_ID=HUM-4' or '1'='1" MEMBER_ROLE=biz_owner DRY_RUN=0
refuse "missing MEMBER_ROLE" TENANT_ID=example-ws HUMAN_ID=HUM-4 DRY_RUN=0
refuse "bad MEMBER_ROLE" TENANT_ID=example-ws HUMAN_ID=HUM-4 MEMBER_ROLE='Dev!' DRY_RUN=0
refuse "DRY_RUN=2" TENANT_ID=example-ws HUMAN_ID=HUM-4 MEMBER_ROLE=biz_owner DRY_RUN=2
refuse "ENV=stg" ENV=stg TENANT_ID=example-ws HUMAN_ID=HUM-4 MEMBER_ROLE=biz_owner DRY_RUN=0

# --- 3. no project SA key -----------------------------------------------------
base=(TENANT_ID=example-ws HUMAN_ID=HUM-4 MEMBER_ROLE=biz_owner)
in_orc 'do_spl_tenant_member_role_remove' "${base[@]}" DRY_RUN=0 GCP_SA_KEY_FILE="$T/nokey.json"; rc=$?
[[ $rc -ne 0 ]] && ! grep -qE '^(psql|proxy-start)' "$T/calls.log" \
  && pass "3. no SA key: refused, no proxy, no psql" || fail "3. no key: rc=$rc $(cat "$T/calls.log") $(cat "$T/out")"

# --- 4. the transaction -------------------------------------------------------
# sql_shape: a REMOVE deletes one row of the set, refuses the primary, a
# non-member and a role not held, and commits only on exactly one row.
sql_shape() {
  grep -qx 'BEGIN;' "$T/stdin" && [[ $(grep -cx 'COMMIT;' "$T/stdin") -eq 1 ]] \
    && [[ $(grep -cx 'ROLLBACK;' "$T/stdin") -eq 4 ]] \
    && grep -qx "SET LOCAL app.tenant_id = :'tenant';" "$T/stdin" \
    && grep -qx '  DELETE FROM tenant_member_roles' "$T/stdin" \
    && grep -q "WHERE tenant_id = :'tenant' AND human_id = :'human' AND role_id = :'role'" "$T/stdin" \
    && grep -q "SELECT :'prim' = '' AS not_member, :'prim' = :'role' AS is_primary," "$T/stdin" \
    && grep -q 'SELECT count(\*) AS n, count(\*) = 1 AS one FROM d \\gset' "$T/stdin" \
    && grep -qx '\\if :one' "$T/stdin" \
    && grep -q "format('refuse-not-member | %s | %s'" "$T/stdin" \
    && grep -q "format('refuse-primary | %s | %s | %s'" "$T/stdin" \
    && grep -q "format('refuse-not-held | %s | %s | %s'" "$T/stdin" \
    && grep -q "format('refuse-count | %s | %s | %s | %s'" "$T/stdin" \
    && grep -q "format('set | %s | %s | %s | %s'" "$T/stdin" \
    && [[ $(grep -ciE '\bdelete\b' "$T/stdin") -eq 1 ]] \
    && ! grep -qiE 'UPDATE[[:space:]]|INSERT[[:space:]]|DELETE FROM tenant_memberships' "$T/stdin" \
    && ! grep -qiE '\b(drop|truncate|alter)\b' "$T/stdin"
}

in_orc 'do_spl_tenant_member_role_remove' "${base[@]}" DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && sql_shape \
  && grep -q '\[tenant=example-ws\]' "$T/calls.log" && grep -q '\[human=HUM-4\]' "$T/calls.log" \
  && grep -q '\[role=biz_owner\]' "$T/calls.log" \
  && ! grep -q 'HUM-4' "$T/stdin" && ! grep -q 'biz_owner' "$T/stdin" \
  && grep -qx "proxy-start as $DEV_SA" "$T/calls.log" \
  && grep -q "OK example-ws member HUM-4 no longer holds biz_owner ($DEV_SA): set | example-ws | HUM-4 | developer | developer" "$T/out" \
  && pass "4. DRY_RUN=0: one transaction, one row deleted from the set, primary untouched, values as -v, as $DEV_SA" \
  || fail "4. real: rc=$rc $(cat "$T/calls.log") $(cat "$T/out") --- $(cat "$T/stdin")"
grep -qF "$DSN_PW" "$T/out" "$T/calls.log" "$T/stdin" && fail "4. the DSN password leaked" || pass "4. the DSN password is in neither output, argv nor SQL"

# RED CONTROL: the ADD action's SQL must fail the REMOVE shape check.
in_orc 'do_spl_tenant_member_role_add' "${base[@]}" DRY_RUN=0
if [[ -s "$T/stdin" ]] && ! sql_shape; then
  pass "4. red control: do_spl_tenant_member_role_add (it inserts) fails the REMOVE SQL check"
else
  fail "4. red control: the add action's SQL passed the REMOVE check (or sent none): $(cat "$T/stdin")"
fi

# --- 5. runner outcomes -------------------------------------------------------
outcome() {
  local label="$1" want="$2" out="$3"; shift 3
  in_orc 'do_spl_tenant_member_role_remove' "${base[@]}" DRY_RUN=0 STUB_PSQL_OUT="$out" "$@"; rc=$?
  [[ $rc -ne 0 ]] && grep -qF "$want" "$T/out" && ! grep -q '^OK ' "$T/out" \
    && pass "5. $label refused" || fail "5. $label: rc=$rc $(cat "$T/out")"
}
outcome "not a member" 'FATAL HUM-4 is not a member of example-ws: nothing changed' 'refuse-not-member | example-ws | HUM-4'
outcome "the primary role" 'FATAL biz_owner is the primary role of HUM-4 in example-ws' 'refuse-primary | example-ws | HUM-4 | biz_owner'
outcome "a role not held" 'FATAL HUM-4 does not hold biz_owner in example-ws: nothing changed' 'refuse-not-held | example-ws | HUM-4 | biz_owner'
outcome "a delete of 2 rows" 'did not touch exactly one row, rolled back' 'refuse-count | 2 | example-ws | HUM-4 | biz_owner'
outcome "a delete of 0 rows" 'did not touch exactly one row, rolled back' 'refuse-count | 0 | example-ws | HUM-4 | biz_owner'
outcome "no removed line" 'FATAL no removed line for biz_owner' 'set | example-ws | HUM-4 | developer | developer'
outcome "an empty read-back" 'FATAL no role set read back' 'removed | example-ws | HUM-4 | biz_owner'
outcome "a set that still holds the role" 'FATAL biz_owner is still in the role set' \
  "$(printf '%s\n' 'removed | example-ws | HUM-4 | biz_owner' 'set | example-ws | HUM-4 | developer | biz_owner,developer')"
outcome "a psql error" 'FATAL removing biz_owner from HUM-4 in example-ws failed' 'ERROR: permission denied' STUB_PSQL_RC=3

echo
if (( fails )); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASS"
