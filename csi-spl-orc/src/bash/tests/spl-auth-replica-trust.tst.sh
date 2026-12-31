#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_auth_replica_trust (SPL-7854, spec 058 "Auth Replicator"
#          section 3), the shell twin of the hub's /v1/auth-replica owner
#          routes. Part A stubs gcloud and psql; part B runs the action's SQL
#          against a REAL throwaway Postgres with the real rdb migrations, as
#          a NON-owner login so rdb 0386 row-level security binds (SKIP when
#          no docker / psql / cached postgres image).
#   A1. DRY_RUN (the default) of trust and revoke prints the plan from cnf
#       and calls no cloud; it names the cnf placeholders, never their desks
#   A4. the prd cnf's box-hidden-NN placeholders resolve through the private
#       overlay's boxes: section; no overlay, an unmapped placeholder, a
#       duplicate or malformed boxes: line are refused before any call
#   A2. bad input is refused before any call: an op, TRUST_BY, a box, a
#       value that would splice into SQL, DRY_RUN=2, an empty cnf source
#   A3. DRY_RUN=0 runs as the env SA through the proxy; every value is a -v
#       variable, absent from the SQL, one transaction
#   B1. trust: the cnf desks become source + replicas, one audit row each;
#       a second run changes nothing and adds no audit row
#   B2. a desk with no live pin, and another live source, are refused and
#       nothing changes; CONTROL: once pinned / revoked, the same trust passes
#   B3. revoke: the trust is revoked with one audit row; a second revoke is
#       refused; list shows the trusts and never a ciphertext
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/spl-auth-replica-trust.func.sh"
T=$(mktemp -d)
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v yq >/dev/null || { echo "FAIL: no yq"; exit 1; }

bash -n "$FUNC" && pass "0. action parses" || fail "0. action syntax"
sqlbody=$(awk 'index($0, "<<'\''SQL'\''") {p=1; next} $0=="SQL" {p=0} p' "$FUNC")
[[ -n "$sqlbody" ]] && ! grep -q '\$' <<<"$sqlbody" \
  && pass "0. the SQL heredocs have no shell expansion" || fail "0. the SQL heredocs are empty or expanded by the shell"

# A ---------------------------------------------------------------------------
PRD_SA=csi-spl-prd@csi-spl-prd.iam.gserviceaccount.com
mkdir -p "$T/home/.gcp/.csi" "$T/stub" "$T/state"
printf '{"type":"service_account","client_email":"%s"}\n' "$PRD_SA" >"$T/home/.gcp/.csi/key-csi-spl-prd.json"
cat >"$T/stub/gcloud" <<'EOF'
#!/usr/bin/env bash
echo "${CLOUDSDK_CONFIG-<unset>}|$*" >>"$STUB_LOG"
case "$*" in
  "auth activate-service-account"*) for a; do [[ "$a" == --key-file=* ]] && jq -r .client_email "${a#*=}" >"$CLOUDSDK_CONFIG/active"; done ;;
  "auth list"*) cat "$CLOUDSDK_CONFIG/active" 2>/dev/null ;;
  "auth print-access-token"*) echo tok ;;
  "secrets versions access"*) echo "postgres://spool_hub:pw@/spool?host=/cloudsql/p:r:i" ;;
esac
exit 0
EOF
cat >"$T/stub/psql" <<'EOF'
#!/usr/bin/env bash
printf 'psql' >>"$STUB_LOG"; printf ' [%s]' "$@" >>"$STUB_LOG"; echo >>"$STUB_LOG"
[[ -t 0 ]] || cat >>"$T_STDIN"
printf '%s\n' 'trusted | box-a | source' 'trusted | box-b | replica'
EOF
for b in cloud-sql-proxy docker; do printf '#!/bin/sh\necho "%s $*" >>"$STUB_LOG"\nexit 1\n' "$b" >"$T/stub/$b"; done
chmod +x "$T/stub/"*
# the real cnf: prd names the desks (read here, never spelled in the test),
# dev names none
PCNF="$APP_ROOT/csi-spl-cnf/csi-spl/prd.env.yaml"
SRC="$(yq -r '.env.box.auth_replicator.trust.source // ""' "$PCNF")"
REPS="$(yq -r '(.env.box.auth_replicator.trust.replicas // []) | join(",")' "$PCNF")"
[[ -n "$SRC" && -n "$REPS" ]] && pass "0. prd cnf names a source and replicas" || fail "0. prd cnf env.box.auth_replicator.trust is empty"
[[ -z "$(yq -r '.env.box.auth_replicator.trust.source // ""' "$APP_ROOT/csi-spl-cnf/csi-spl/dev.env.yaml")" ]] || fail "0. dev cnf names a source: A2's control is gone"
[[ "$SRC" =~ ^box-hidden-[0-9][0-9]+$ ]] && pass "0. the prd source is a box-hidden placeholder" || fail "0. the prd source is not a box-hidden placeholder"
# the fixture overlay: fake slugs for the cnf's hidden workspaces (do_spl_cloud_cnf
# resolves those), fake desks for every box-hidden placeholder of the prd cnf
OVL="$T/home/.gcp/.csi/csi-spl-private.yaml"
mk_overlay() { # mk_overlay [extra boxes: lines...] -> OVL; no args = the full map
  { echo "workspaces:"
    grep -ohE 'ws-hidden-[0-9]+' "$APP_ROOT/csi-spl-cnf/csi-spl/prd.env.json" "$APP_ROOT/csi-spl-cnf/csi-spl/dev.env.json" | sort -u |
      awk '{ n = $0; sub(/^ws-hidden-/, "", n); printf "  %s: fake-ws-%s\n", $0, n }'
    echo "boxes:"
    if (($#)); then printf '%s\n' "$@"; else
      for t in $(printf '%s\n' "$SRC" ${REPS//,/ } | grep -E '^box-hidden-' | sort -u); do echo "  $t: desk-${t#box-hidden-}"; done
    fi; } >"$OVL"
}
want() { local d; for d in $SRC ${REPS//,/ }; do [[ "$d" == box-hidden-* ]] && d="desk-${d#box-hidden-}"; printf '%s\n' "$d"; done | paste -sd,; }
mk_overlay; WANT="$(want)"; WSRC="${WANT%%,*}"

in_orc() {
  : >"$T/calls.log"; : >"$T/stdin"
  env -u CLOUDSDK_CONFIG -u ACCOUNT -u GCP_ACCOUNT -u DRY_RUN -u TENANT_ID -u TRUST_BY -u AUTH_REPLICA_OP -u AUTH_REPLICA_BOX \
    HOME="$T/home" SPL_PRIVATE_CNF="$OVL" PATH="$T/stub:$PATH" STUB_LOG="$T/calls.log" T_STDIN="$T/stdin" \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state" SPOOL_TEST=1 \
    ENV=prd TENANT_ID=t1 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    spl_sql_proxy_start() { SPL_PROXY_PORT=1; echo "proxy-start as $GCP_ACCOUNT" >>"$STUB_LOG"; }
    spl_sql_proxy_stop() { echo proxy-stop >>"$STUB_LOG"; }
    do_spl_auth_replica_trust' >"$T/out" 2>&1 </dev/null
}

in_orc AUTH_REPLICA_OP=trust TRUST_BY=HUM-10; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -qF "the cnf desks $SRC ($REPS): the first as source" "$T/out" \
  && ! grep -q 'desk-' "$T/out" \
  && pass "A1. trust DRY_RUN (default): the cnf desks, no cloud" || fail "A1. trust dry: rc=$rc $(cat "$T/out" "$T/calls.log")"
in_orc AUTH_REPLICA_OP=revoke AUTH_REPLICA_BOX=box-b TRUST_BY=HUM-10; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q "DRY_RUN would revoke box-b's trust in t1" "$T/out" \
  && pass "A1. revoke DRY_RUN: the plan, no cloud" || fail "A1. revoke dry: rc=$rc $(cat "$T/out")"

refuse() {
  local label="$1"; shift
  in_orc "$@"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls.log" ]] && pass "A2. $label refused before any call" || fail "A2. $label: rc=$rc $(cat "$T/out" "$T/calls.log")"
}
refuse "AUTH_REPLICA_OP=grant" AUTH_REPLICA_OP=grant TRUST_BY=HUM-10 DRY_RUN=0
refuse "trust without TRUST_BY" AUTH_REPLICA_OP=trust DRY_RUN=0
refuse "TRUST_BY=operator" AUTH_REPLICA_OP=trust TRUST_BY=operator DRY_RUN=0
refuse "injected TRUST_BY" AUTH_REPLICA_OP=trust "TRUST_BY=HUM-1' or '1'='1" DRY_RUN=0
refuse "revoke without a box" AUTH_REPLICA_OP=revoke TRUST_BY=HUM-10 DRY_RUN=0
refuse "injected box" AUTH_REPLICA_OP=revoke "AUTH_REPLICA_BOX=x'; drop table pins; --" TRUST_BY=HUM-10 DRY_RUN=0
refuse "DRY_RUN=2" AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 DRY_RUN=2
refuse "bad tenant" AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 TENANT_ID=T_1 DRY_RUN=0
refuse "dev, whose cnf names no source" ENV=dev AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 DRY_RUN=0

# A4: the placeholders and the overlay
H2="$(grep -E "^box-hidden-" <<<"${REPS//,/$'\n'}" | sed -n 1p)"
[[ -n "$H2" ]] && pass "A4. the prd replicas hold a placeholder too" || fail "A4. the prd replicas hold no box-hidden placeholder"
mk_overlay "  $SRC: desk-x"
refuse "a replica placeholder the overlay does not map (A4)" AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 DRY_RUN=0
grep -qF "does not resolve the cnf trust list: $H2" "$T/out" && ! grep -q 'desk-x' "$T/out" \
  && pass "A4. the FATAL names the placeholder, not a desk" || fail "A4. unmapped: $(cat "$T/out")"
# SPL-9889: the third replica, a member's PC the owner trusts. An overlay from
# before its line is a FATAL that names it, before any call
H3="$(grep -E "^box-hidden-" <<<"${REPS//,/$'\n'}" | sed -n 2p)"
[[ -n "$H3" && "$(tr ',' '\n' <<<"$REPS" | sort -u | wc -l)" == 3 ]] && pass "A4. the prd trust names three replicas" || fail "A4. the prd trust does not name three replicas: $REPS"
mk_overlay "  $SRC: desk-x" "  $H2: desk-y"
refuse "the third replica's line missing in the overlay (A4)" AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 DRY_RUN=0
[[ -n "$H3" ]] && grep -qF "does not resolve the cnf trust list: $H3" "$T/out" && ! grep -q 'desk-[xy]' "$T/out" \
  && pass "A4. the FATAL names the third placeholder, not a desk" || fail "A4. third unmapped: $(cat "$T/out")"
mk_overlay "  $SRC: desk-x" "  $H2: desk-x"
refuse "two placeholders on one desk (A4)" AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 DRY_RUN=0
mk_overlay "  $SRC: Desk_X" "  $H2: desk-y"
refuse "a malformed boxes: line (A4)" AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 DRY_RUN=0
rm -f "$OVL"
refuse "no private overlay (A4)" AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 DRY_RUN=0
grep -q 'private overlay is missing' "$T/out" && pass "A4. no overlay: FATAL names it" || fail "A4. no overlay: $(cat "$T/out")"
mk_overlay

in_orc AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && grep -qx "proxy-start as $PRD_SA" "$T/calls.log" \
  && grep -q '\[tenant=t1\]' "$T/calls.log" && grep -q '\[by=HUM-10\]' "$T/calls.log" \
  && grep -qF "[source=$WSRC]" "$T/calls.log" && grep -qF "[boxes=$WANT]" "$T/calls.log" \
  && ! grep -qF -e HUM-10 -e "$WSRC" "$T/stdin" && grep -qx 'BEGIN;' "$T/stdin" && grep -qx 'COMMIT;' "$T/stdin" \
  && grep -q 'trusted | box-a | source' "$T/out" \
  && pass "A3. DRY_RUN=0: as the prd SA, the desks the overlay maps as -v, one transaction" || fail "A3. real: rc=$rc $(cat "$T/calls.log" "$T/out")"

# B ---------------------------------------------------------------------------
PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
if ! command -v docker >/dev/null || ! command -v psql >/dev/null || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1; then
  echo "SKIP: part B, no docker / psql / cached $PG_IMAGE image"
  (( fails == 0 )) && { echo "ALL PASS"; exit 0; }; echo "$fails FAILED"; exit 1
fi
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
BIN="$T/spool"
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { fail "spool build"; exit 1; }
PG_CTR="spl-auth-replica-trust-pg-$$"
docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
  -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$TEST_DIR/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
"$BIN" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || { fail "migrate"; exit 1; }
q() { PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" -c "$1"; }
q "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 "$OWNER_DSN" -v runtime_role=spool_rt \
  -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || { fail "grants"; exit 1; }
for t in t1 t2; do q "INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('$t', decode(repeat('ab', 32), 'hex'))" >/dev/null; done
pin() { q "INSERT INTO pins (tenant_id, box_id, pubkey) VALUES ('$1', '$2', decode(md5('$1/$2') || md5('$2/$1'), 'hex'))" >/dev/null; }
pin t1 box-a; pin t1 box-b; pin t2 box-c
trusts() { q "SELECT coalesce(string_agg(box_id || ':' || role || ':' || CASE WHEN revoked_at IS NULL THEN 'live' ELSE 'revoked' END, ',' ORDER BY box_id), '') FROM auth_replica_boxes WHERE tenant_id = '$1'"; }
audits() { q "SELECT coalesce(string_agg(box_id || ':' || op || ':' || actor || ':' || result, ',' ORDER BY id), '') FROM auth_replica_audit WHERE tenant_id = '$1'"; }

# runb <op> <tenant> <by> <source> <replicas csv> <box>: the runner against the real DB, as the runtime login
runb() {
  env FUNC="$FUNC" SPL_PROXY_DSN="$RT_DSN" GCP_ACCOUNT=sa@example.com bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "${FUNC%/src/bash/run/*}/lib/bash/funcs/spl-cloud-cnf.func.sh"
    source "$FUNC"
    _spl_auth_replica_trust_run "$@"' _ "$@" claude >"$T/o" 2>&1
}

runb trust t1 HUM-10 box-a box-b ""; rc=$?
[[ $rc -eq 0 && "$(trusts t1)" == "box-a:source:live,box-b:replica:live" && "$(audits t1)" == "box-a:trust:HUM-10:source,box-b:trust:HUM-10:replica" ]] \
  && grep -q 'trusted | box-a | source' "$T/o" \
  && pass "B1. trust: the source and the replica, one audit row each" || fail "B1. rc=$rc $(cat "$T/o") / $(trusts t1) / $(audits t1)"
runb trust t1 HUM-10 box-a box-b ""; rc=$?
[[ $rc -eq 0 && "$(audits t1)" == "box-a:trust:HUM-10:source,box-b:trust:HUM-10:replica" ]] && grep -q 'nothing to change' "$T/o" \
  && pass "B1. a second trust changes nothing, no audit row" || fail "B1. second rc=$rc $(cat "$T/o") / $(audits t1)"

runb trust t2 HUM-10 box-c box-x ""; rc=$?
[[ $rc -ne 0 && -z "$(trusts t2)" && -z "$(audits t2)" ]] && grep -q 'FATAL no live pin of box-x in t2' "$T/o" \
  && pass "B2. a desk with no live pin is refused, nothing trusted" || fail "B2. unpinned rc=$rc $(cat "$T/o") / $(trusts t2)"
runb trust t1 HUM-10 box-b box-a ""; rc=$?
[[ $rc -ne 0 && "$(trusts t1)" == "box-a:source:live,box-b:replica:live" ]] && grep -q 'FATAL box-a is t1.s live source' "$T/o" \
  && pass "B2. another live source is refused, nothing changed" || fail "B2. source taken rc=$rc $(cat "$T/o") / $(trusts t1)"
pin t2 box-x; runb trust t2 HUM-10 box-c box-x ""; rc=$?
[[ $rc -eq 0 && "$(trusts t2)" == "box-c:source:live,box-x:replica:live" ]] \
  && pass "B2. CONTROL: once pinned, the same trust passes" || fail "B2. control rc=$rc $(cat "$T/o") / $(trusts t2)"

runb revoke t1 HUM-10 "" "" box-b; rc=$?
[[ $rc -eq 0 && "$(trusts t1)" == "box-a:source:live,box-b:replica:revoked" && "$(audits t1)" == *",box-b:revoke:HUM-10:ok" ]] \
  && pass "B3. revoke: revoked, one audit row" || fail "B3. revoke rc=$rc $(cat "$T/o") / $(trusts t1)"
runb revoke t1 HUM-10 "" "" box-b; rc=$?
[[ $rc -ne 0 ]] && grep -q 'FATAL box-b holds no live trust in t1' "$T/o" \
  && pass "B3. a second revoke is refused" || fail "B3. second revoke rc=$rc $(cat "$T/o")"
runb trust t1 HUM-10 box-a box-b ""; rc=$?
[[ $rc -eq 0 && "$(trusts t1)" == "box-a:source:live,box-b:replica:live" && "$(audits t1)" == *",box-b:revoke:HUM-10:ok,box-b:trust:HUM-10:replica" ]] \
  && pass "B3. a revoked trust is renewed by the next trust" || fail "B3. renew rc=$rc $(cat "$T/o") / $(audits t1)"
q "SET app.tenant_id = 't1'; INSERT INTO auth_replica_blobs (tenant_id, kind, sealed, recipients, account_label, expires_at, published_by)
   VALUES ('t1', 'claude', '-----BEGIN AGE ENCRYPTED FILE-----SECRET-CIPHER', ARRAY['age1x'], 'acct-0123abcd', now() + interval '1 hour', 'box-a')" >/dev/null
runb list t1 "" "" "" ""; rc=$?
[[ $rc -eq 0 ]] && grep -q '^box | box-a | source | trusted by HUM-10' "$T/o" && grep -q '^copy | claude | acct-0123abcd | expires .* | published by box-a' "$T/o" \
  && ! grep -q 'SECRET-CIPHER\|AGE ENCRYPTED' "$T/o" \
  && pass "B3. list: the trusts and the copy, never the ciphertext" || fail "B3. list rc=$rc $(cat "$T/o")"

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
