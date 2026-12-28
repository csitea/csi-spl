#!/usr/bin/env bash
# shellcheck disable=SC2319 # ok reads the $? of the condition before it, on purpose
# shellcheck disable=SC2016 # run_fn's snippet expands in the child shell, on purpose
#------------------------------------------------------------------------------
# Purpose: the one DB read of do_spl_workspace_delete (spec 203 row B7),
#          _spl_wdx_facts_sql, run as it is against a REAL throwaway Postgres
#          with every migration of csi-spl-rdb, as a NON-owner login, so row
#          level security binds. spl-workspace-delete.tst.sh stubs the DB by a
#          label in the query, so a wrong table or column would pass it; this
#          read finds the overlay files to erase and the live lanes that stop
#          a deletion.
#   1. the facts of wsa: its own overlay keys only, every fleet box with this
#      one as "local", a box of its own that is not the fleet's, its live
#      lanes (by workspace and by its repository), not the done ones
#   2. the record is 0600, and a second read adds to it, never replaces it
#   3. an unknown workspace is refused; with a record of an earlier run it is
#      read, with no key and no lane
#   4. RED CONTROL: a wrong table, a wrong column and a read without the
#      operator scope turn 1 into a refusal or a failure
#   No SKIP: where no Postgres can start this FAILS (CI: the orc-suite job).
#------------------------------------------------------------------------------
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
FUNC="$PROJ_ROOT/lib/bash/funcs/spl-workspace-delete-facts.func.sh"
T="$(mktemp -d)"; fails=0
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }

PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
miss=""
command -v docker >/dev/null || miss+=" docker"
command -v psql >/dev/null || miss+=" psql"
[[ -n "$miss" ]] || docker image inspect "$PG_IMAGE" >/dev/null 2>&1 || miss+=" a cached $PG_IMAGE image"
if [[ -n "$miss" ]]; then
  echo "FAIL: no real Postgres can start here (missing:$miss); this test never skips: run it where one can (CI: the wf 10 orc-suite job)"
  exit 1
fi
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
BIN="$T/spool"
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { fail "spool build"; exit 1; }
PG_CTR="spl-wdel-facts-pg-$$"
docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
  -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$HERE/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
"$BIN" migrate --db "$OWNER_DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null || { fail "migrate"; exit 1; }
psql_owner() { psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" "$@"; }
# A NON-owner, non-superuser login: only then does FORCE ROW LEVEL SECURITY bind.
psql_owner -c "CREATE ROLE spool_rt LOGIN NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
psql_owner -v runtime_role=spool_rt -f "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql" >/dev/null || { fail "grants"; exit 1; }

# replica: the parent rows a table's foreign keys want are not this test's matter
seed() { psql_owner -c "SET session_replication_role = replica; $1" >/dev/null || fail "seed: $1"; }
for t in wsa wsb; do
  seed "INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('$t', decode(repeat('ab', 32), 'hex'));
    INSERT INTO workspace_repos (tenant_id, repo_slug, project_slug, is_primary, repo_web_url) VALUES ('$t', 'acme/shop-$t', 'shop', true, 'https://github.com/acme/shop-$t');
    INSERT INTO repo_doc_edits (edit_id, tenant_id, human_id, actor_kind, path, base_blob, overlay_key, text_sha256, author_name, author_email, author_source, status, next_try_at, first_saved_at)
    VALUES (gen_random_uuid(), '$t', 'HUM-1', 'member', 'a b.md', 'b', '.edits/a b.md/$t.md', 's', 'n', 'n@example.com', 'signin', 'queued', now(), now());
    INSERT INTO pins (tenant_id, box_id, pubkey) SELECT '$t', b, sha256(convert_to('$t' || b, 'UTF8')) FROM unnest(ARRAY['box-wui', 'box-b', 'own-$t']) b"
done
seed "DELETE FROM fleet_desk_boxes; INSERT INTO fleet_desk_boxes (box_id, added_by) VALUES ('box-a', 'x'), ('box-b', 'x')"
# lane <n> <tenant> <repo> <state>
lane() { seed "INSERT INTO fleet_lanes (tenant_id, fleet, agent_id, agent_box, repo, state, writer_box, topic, issue_key) VALUES ('$2', 'main', 'c-10$1', 'box-b', '$3', '$4', 'box-b', gen_random_uuid()::text, 'ABC-1')"; }
lane 1 wsa '' live; lane 2 wsb shop-wsa live; lane 3 wsb shop-wsa 'done'; lane 4 wsb shop-wsb live

# run_fn <func file> <snippet>: the orc libs, then <func file> over the real
# one, with spl_via_proxy pointed at the runtime login; sets out and rc
run_fn() {
  out=$(env R="$PROJ_ROOT" F="$1" RT_DSN="$RT_DSN" ENV=dev SPOOL_DESK_BOX=box-a SPL_VAR_APP_DIR="$T/var" SN="$2" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$R"/lib/bash/funcs/*.func.sh; do source "$f"; done
    source "$F"
    spl_via_proxy() { echo "proxy up"; SPL_PROXY_DSN="$RT_DSN" "$@"; }
    eval "$SN"' 2>&1 </dev/null); rc=$?
}
ok() { if (($2 == 0)); then pass "$1"; else fail "$1: rc=$rc $(tail -4 <<<"$out" | tr '\n' ';')"; fi; }

REC="$T/var/workspace-delete/dev-wsa.overlay-keys"
SHOW='echo "boxes=$SPL_WDX_BOXES own=$SPL_WDX_OWN_BOXES lanes=$SPL_WDX_LANES"'
facts_green() { # <func file>
  rm -f "$REC"; run_fn "$1" "spl_wdx_facts wsa && $SHOW"
  [[ $rc == 0 && "$out" == 'boxes=local box-b own=1 lanes=2' && "$(cat "$REC")" == '.edits/a b.md/wsa.md' ]]
}
facts_green "$FUNC"; ok "1. facts: wsa's own key, the fleet's boxes, 1 box of its own, 2 live lanes" $?
[[ "$(stat -c %a "$REC")" == 600 ]]; ok "2. the record is 0600" $?
echo '.edits/old.md/x.md' >>"$REC"; run_fn "$FUNC" 'spl_wdx_facts wsa'
[[ $rc == 0 && "$(paste -sd, "$REC")" == '.edits/a b.md/wsa.md,.edits/old.md/x.md' ]]; ok "2. a key of an earlier read stays in the record" $?
run_fn "$FUNC" 'spl_wdx_facts wsz'
[[ $rc != 0 && ! -e "${REC/wsa/wsz}" ]] && grep -q "no workspace 'wsz'" <<<"$out"; ok "3. an unknown workspace is refused" $?
: >"${REC/wsa/wsz}"; run_fn "$FUNC" "spl_wdx_facts wsz && $SHOW"
[[ $rc == 0 && "$out" == 'boxes=local box-b own=0 lanes=0' ]]; ok "3. with the record of an earlier run it is read" $?

# control <name> <sed expr>: the same read with one change must not pass
control() {
  local m="$T/$1.func.sh"; sed "$2" "$FUNC" >"$m"
  if cmp -s "$FUNC" "$m"; then fail "4. CONTROL $1: the sed changed nothing"; return; fi
  ! facts_green "$m"; ok "4. CONTROL $1: the read does not pass (rc=$rc)" $?
}
control wrong-table 's/FROM repo_doc_edits /FROM repo_doc_editz /'
control wrong-column 's/l\.state <>/l.status <>/'
control no-operator-scope "/SET LOCAL app.rls_scope/d"

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
