#!/usr/bin/env bash
# shellcheck disable=SC2319 # ok reads the $? of the condition before it, on purpose
# shellcheck disable=SC2016 # run_fn's snippet expands in the child shell, on purpose
#------------------------------------------------------------------------------
# Purpose: the two repository reads of a full workspace deletion (spec 203 row
#          B6, spl-workspace-delete-stores.func.sh), _spl_wdel_repos_sql and
#          _spl_wdel_shared_sql, run as they are against a REAL throwaway
#          Postgres carrying every migration of csi-spl-rdb, as a NON-owner
#          login (runtime-grants.sql), so FORCE row level security binds and
#          the operator scope the reads set is what lets them see each
#          workspace. spl-workspace-delete-stores.tst.sh stubs the DB by the
#          label in the query text, so a wrong table or column passed it
#          (SPL-9511 review, W1); these queries decide whether a customer's
#          GitHub repository is erased.
#   1. repos: wsa's two rows, the primary marked, slug order, the tenant
#      counted; spl_wdel_repos_record writes them (0600); an unknown
#      workspace reads "wdel-tenant 0" and no repository
#   2. shared: a repository only wsa has rows of is not shared, with another
#      workspace's look-alike rows in all four tables; the reads saw every
#      workspace_repos row (wdel-seen 3)
#   3. one row of another workspace in EACH of workspace_repos,
#      release_notes, estate_deploys and commit_human_time makes it shared,
#      that table named with its count. workspace_repos refuses a second
#      workspace's row of a slug (index workspace_repos_slug_once, rdb 0266):
#      that refusal is checked, then the index is dropped in this throwaway
#      DB so the read's own count of that table is proven too
#   4. an upper-case slug in release_notes, estate_deploys or
#      commit_human_time (workspace_repos refuses one, rdb 0266) is found
#   5. RED CONTROL: a wrong table name and a wrong column name in each of the
#      two reads (4 copies of the func file) turn the green cases of 1 and 2
#      into a refusal
#   6. row level security that hides the rows (the operator policies
#      dropped) reads "wdel-seen 0" and is refused, with a shared row present
#   No SKIP: where no Postgres can start this FAILS. CI runs it in the
#   wf 10 orc-suite job ("orc: hermetic ... action tests"), which caches the
#   image, sets up Go and fails on any unlisted SKIP.
#------------------------------------------------------------------------------
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"; APP_ROOT="$(cd "$PROJ_ROOT/.." && pwd)"
FUNC="$PROJ_ROOT/lib/bash/funcs/spl-workspace-delete-stores.func.sh"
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
PG_CTR="spl-wdel-repo-pg-$$"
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

SHA1=1111111111111111111111111111111111111111; SHA2=2222222222222222222222222222222222222222
# row <table> <tenant> <slug> [sha]: one row of <tenant> naming <slug> in
# <table>, as the superuser (no RLS). commit_human_time's parent note is not
# written (session_replication_role = replica skips the FK trigger), so its
# case counts only its own table.
row() {
  local sha="${4:-$SHA1}"
  case "$1" in
    workspace_repos) psql_owner -c "INSERT INTO workspace_repos (tenant_id, repo_slug, project_slug, is_primary, repo_web_url)
      VALUES ('$2', '$3', 'shop', false, 'https://github.com/$3')" ;;
    release_notes) psql_owner -c "INSERT INTO release_notes (tenant_id, repo_slug, sha, committed_at, subject, state)
      VALUES ('$2', '$3', '$sha', now(), 's', 'ok')" ;;
    estate_deploys) psql_owner -c "INSERT INTO estate_deploys (deploy_id, env, component, version, commit_sha, status, tenant_id, repo_slug)
      VALUES (gen_random_uuid()::text, 'dev', 'hub', 'v1.0.0', '$sha', 'success', '$2', '$3')" ;;
    commit_human_time) psql_owner -c "SET session_replication_role = replica;
      INSERT INTO commit_human_time (tenant_id, repo_slug, sha, day_bucket, issue_key, minutes)
      VALUES ('$2', '$3', '$sha', current_date, 'ABC-1', 5)" ;;
  esac >/dev/null || fail "seed: $1 $2 $3"
}
unrow() { psql_owner -c "DELETE FROM $1 WHERE tenant_id = '$2' AND repo_slug = '$3'" >/dev/null || fail "unseed: $1 $2 $3"; }
TABLES=(workspace_repos release_notes estate_deploys commit_human_time)
for t in wsa wsb; do
  psql_owner -c "INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('$t', decode(repeat('ab', 32), 'hex'));
    INSERT INTO software_projects (tenant_id, project_slug, name) VALUES ('$t', 'shop', 'shop')" >/dev/null || fail "seed: tenant $t"
done
psql_owner -c "INSERT INTO workspace_repos (tenant_id, repo_slug, project_slug, is_primary, repo_web_url)
  VALUES ('wsa', 'acme/shop', 'shop', true, 'https://github.com/acme/shop')" >/dev/null || fail "seed: wsa primary"
row workspace_repos wsa acme/docs
for tb in release_notes estate_deploys commit_human_time; do row "$tb" wsa acme/shop; done
for tb in "${TABLES[@]}"; do row "$tb" wsb acme/other; done

# run_fn <func file> <snippet>: the orc libs, then <func file> over the real
# one, with spl_via_proxy pointed at the runtime login; sets out and rc
run_fn() {
  out=$(env R="$PROJ_ROOT" F="$1" RT_DSN="$RT_DSN" ENV=dev SPL_VAR_APP_DIR="$T/var" SN="$2" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$R"/lib/bash/funcs/*.func.sh; do source "$f"; done
    source "$F"
    spl_via_proxy() { SPL_PROXY_DSN="$RT_DSN" "$@"; }
    eval "$SN"' 2>&1 </dev/null); rc=$?
}
ok() { if (($2 == 0)); then pass "$1"; else fail "$1: rc=$rc $(tail -4 <<<"$out" | tr '\n' ';')"; fi; }

# --- 1. repos ------------------------------------------------------------------------
REC="$T/var/workspace-delete/dev-wsa.repos.json"
repos_green() { # <func file> -> rc 0 when the record holds wsa's two rows
  run_fn "$1" 'spl_wdel_repos_record wsa'
  ((rc == 0)) && [[ "$(jq -r '[.[] | "\(.slug):\(.primary):\(.provider):\(.url)"] | join(",")' "$REC" 2>/dev/null)" == \
    'acme/docs:false:github:https://github.com/acme/docs,acme/shop:true:github:https://github.com/acme/shop' ]]
}
run_fn "$FUNC" 'spl_via_proxy _spl_wdel_repos_sql wsa'
[[ $rc == 0 && "$(sed -n 1p <<<"$out")" == 'wdel-tenant 1' && "$(sed -n '$p' <<<"$out")" == wdel-end &&
  "$(sed -n 's/^wdel-repo //p' <<<"$out" | jq -r .slug | paste -sd,)" == acme/docs,acme/shop ]]; ok "1. repos: the read gives wsa's tenant row and its two repositories in slug order" $?
rm -f "$REC"; repos_green "$FUNC"; ok "1. repos: spl_wdel_repos_record writes both rows, the primary marked" $?
[[ "$(stat -c %a "$REC" 2>/dev/null)" == 600 ]]; ok "1. repos: the record is 0600" $?
run_fn "$FUNC" 'spl_via_proxy _spl_wdel_repos_sql wsz'
[[ $rc == 0 && "$out" == $'wdel-tenant 0\nwdel-end' ]]; ok "1. repos: an unknown workspace reads wdel-tenant 0 and no repository" $?

# --- 2. not shared -------------------------------------------------------------------
shared_green() { run_fn "$1" 'spl_wdel_repo_unshared wsa acme/shop'; ((rc == 0)); }
shared_green "$FUNC"; ok "2. shared: a repository only wsa has rows of is not shared (wsb's acme/other in all four tables)" $?
run_fn "$FUNC" 'spl_via_proxy _spl_wdel_shared_sql wsa acme/shop'
[[ $rc == 0 ]] && grep -qx 'wdel-seen 3' <<<"$out" && [[ "$(grep -c '^wdel-shared [a-z_]* 0$' <<<"$out")" == 4 ]]; ok "2. shared: the runtime login saw all 3 workspace_repos rows, 4 tables counted 0" $?

# --- 3. one other workspace's row per table ------------------------------------------
if psql_owner -c "INSERT INTO workspace_repos (tenant_id, repo_slug, project_slug, is_primary, repo_web_url)
  VALUES ('wsb', 'acme/shop', 'shop', false, 'https://github.com/acme/shop')" >/dev/null 2>"$T/dup.err"; then rc=1
else grep -q workspace_repos_slug_once "$T/dup.err"; rc=$?; fi
out="$(cat "$T/dup.err")"
ok "3. shared: the schema refuses a second workspace's workspace_repos row of acme/shop (workspace_repos_slug_once)" $rc
psql_owner -c "DROP INDEX workspace_repos_slug_once" >/dev/null || fail "3. drop index workspace_repos_slug_once"
for tb in "${TABLES[@]}"; do
  row "$tb" wsb acme/shop "$SHA2"
  run_fn "$FUNC" 'spl_wdel_repo_unshared wsa acme/shop'
  [[ $rc != 0 ]] && grep -q "acme/shop is shared: other workspaces have rows of it: $tb 1\$" <<<"$out"; ok "3. shared: a row of wsb in $tb alone makes it shared" $?
  unrow "$tb" wsb acme/shop
done

# --- 4. upper case -------------------------------------------------------------------
for tb in release_notes estate_deploys commit_human_time; do
  row "$tb" wsb ACME/Shop "$SHA2"
  run_fn "$FUNC" 'spl_wdel_repo_unshared wsa acme/shop'
  [[ $rc != 0 ]] && grep -q "is shared: other workspaces have rows of it: $tb 1\$" <<<"$out"; ok "4. shared: an upper-case ACME/Shop in $tb is found" $?
  unrow "$tb" wsb ACME/Shop
done
shared_green "$FUNC"; ok "4. shared: with the rows of 3 and 4 gone it is not shared again" $?

# --- 5. RED CONTROL: a wrong table or column in each read -----------------------------
# mutant <name> <sed expr>: m becomes a copy of the func file with one
# change; a sed that changes nothing is a FAIL (in this shell, not a subshell)
mutant() {
  m="$T/$1.func.sh"; sed "$2" "$FUNC" >"$m"
  ! cmp -s "$FUNC" "$m" || { fail "5. control $1: the sed changed nothing"; return 1; }
}
if mutant repos-table "s/FROM workspace_repos WHERE tenant_id = :'t'/FROM workspace_repoz WHERE tenant_id = :'t'/"; then
  rm -f "$REC"; ! repos_green "$m" && grep -q 'FATAL cannot read the repositories' <<<"$out"; ok "5. CONTROL: the repos read with table workspace_repoz is refused" $?
fi
if mutant repos-column "s/'primary', is_primary,/'primary', is_primari,/"; then
  rm -f "$REC"; ! repos_green "$m" && grep -q 'FATAL cannot read the repositories' <<<"$out"; ok "5. CONTROL: the repos read with column is_primari is refused" $?
fi
if mutant shared-table 's/FROM commit_human_time WHERE/FROM commit_human_tyme WHERE/'; then
  ! shared_green "$m" && grep -q 'FATAL cannot read who else uses acme/shop' <<<"$out"; ok "5. CONTROL: the shared read with table commit_human_tyme is refused" $?
fi
if mutant shared-column 's/FROM estate_deploys WHERE lower(repo_slug)/FROM estate_deploys WHERE lower(repo_slugg)/'; then
  ! shared_green "$m" && grep -q 'FATAL cannot read who else uses acme/shop' <<<"$out"; ok "5. CONTROL: the shared read with column repo_slugg is refused" $?
fi

# --- 6. row level security hides the rows ------------------------------------------------
row release_notes wsb acme/shop "$SHA2"
for tb in "${TABLES[@]}"; do psql_owner -c "DROP POLICY operator_scope ON $tb" >/dev/null || fail "6. drop policy on $tb"; done
run_fn "$FUNC" 'spl_via_proxy _spl_wdel_shared_sql wsa acme/shop'
[[ $rc == 0 ]] && grep -qx 'wdel-seen 0' <<<"$out"; ok "6. RLS: with the operator policies gone the read sees wdel-seen 0" $?
run_fn "$FUNC" 'spl_wdel_repo_unshared wsa acme/shop'
[[ $rc != 0 ]] && grep -q 'no workspace_repos row at all is readable' <<<"$out"; ok "6. RLS: a check that sees nothing is refused, not passed (a shared row is there)" $?

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
