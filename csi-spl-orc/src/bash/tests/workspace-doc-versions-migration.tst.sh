#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: rdb 0391_workspace_doc_versions.sql (spec 205 row V1, section 7
#          T1, SPL-7671) against a REAL throwaway Postgres 16 with every rdb
#          migration and the runtime grants, written by the RUNTIME login
#          (non-owner, so FORCE RLS binds) in a tenant scope.
#          SKIP when no docker / psql / cached postgres image.
#   0. the file re-applies as the owner with nothing changed (idempotent),
#      runtime-grants.sql too; FORCE RLS on both tables; a non-superuser
#      table owner without a scope reads 0 rows
#   1. workspace_doc_content_sha: 64 hex, equal for reordered nested and
#      Unicode attrs, equal to sha256sum of title NUL body NUL attrs::text
#      computed outside Postgres, no digest()/pgcrypto in its body
#   2. refused, each naming its constraint: closed version with tree NULL,
#      open version with a tree, a tree that is not an object, a second open
#      version, a label without label_by, an unknown kind, a cross-tenant
#      doc_id (version and snapshot), a bad content_sha
#   3. the immutability trigger: the seal commits; on a sealed version a
#      tree, edit_count or closed_at change is refused, a label set / rename
#      / clear with label_by and label_at commits, a clear with label_by ''
#      is refused; on an open version a label change without label_by is
#      refused, a fold commits
#   4. runtime grants: DELETE on workspace_doc_version and UPDATE on
#      workspace_doc_item_snap are refused (permission denied); INSERT ON
#      CONFLICT DO NOTHING on a snapshot commits; the doc delete cascades
#   5. RLS: another tenant reads 0 rows; the system tenant's rows are read
#      by every tenant; a doc locked to HUM-1 shows its versions and snaps to
#      HUM-1 only (HUM-2, no human, operator scope: 0)
#   CONTROL: with the trigger dropped a sealed tree change and a label clear
#      with label_by '' commit; with human_lock dropped HUM-2 reads the
#      locked doc's version and snapshot; with DELETE / UPDATE granted back
#      the runtime delete and update commit
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
SQL_DIR="$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub"
migs=("$SQL_DIR"/[0-9][0-9][0-9][0-9]_workspace_doc_versions.sql)
MIG="${migs[0]}"
# rdb 0414 (SPL-8979) adds a leading term to this file's two human_lock
# policies; re-applying this file alone re-creates them without it, so the
# re-apply runs the later file after it, as a fresh database would.
later=("$SQL_DIR"/[0-9][0-9][0-9][0-9]_workspace_delete.sql)
GRANTS="$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub-roles/runtime-grants.sql"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
cleanup() { [[ -n "${PG_CTR:-}" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT

[[ -f "$MIG" ]] || { echo "FAIL: no NNNN_workspace_doc_versions.sql in $SQL_DIR"; exit 1; }
PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
if ! command -v docker >/dev/null || ! command -v psql >/dev/null || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1; then
  echo "SKIP: no docker / psql / cached $PG_IMAGE image"
  echo "ALL PASS"; exit 0
fi
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
BIN="$T/spool"
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { fail "spool build"; exit 1; }
PG_CTR="spl-wsdocver-pg-$$"
docker run -d --rm --pull never --name "$PG_CTR" -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool \
  -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$TEST_DIR/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
OWNER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
RT_DSN="postgres://spool_rt:rt@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
TO_DSN="postgres://spool_tblown:to@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
"$BIN" migrate --db "$OWNER_DSN" --sql-dir "$SQL_DIR" >/dev/null || { fail "migrate"; exit 1; }
q() { PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 -At "$OWNER_DSN" -c "$1"; }
grants() {
  PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 "$OWNER_DSN" -v runtime_role=spool_rt -f "$GRANTS" >/dev/null
}
q "CREATE ROLE spool_rt LOGIN NOSUPERUSER NOBYPASSRLS NOCREATEDB NOCREATEROLE PASSWORD 'rt'" >/dev/null
grants || { fail "grants"; exit 1; }
for t in t1 t2; do
  q "INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('$t', decode(repeat('ab', 32), 'hex'))" >/dev/null
done

uuid() { cat /proc/sys/kernel/random/uuid; }
# tx <tenant> <sql> [human]: ONE transaction as the runtime login in the
# tenant's scope (and app.doc_human_id when given); psql's output, rc != 0 on
# any error.
tx() {
  printf "BEGIN;\nSET LOCAL app.tenant_id = '%s';\nSET LOCAL app.doc_human_id = '%s';\n%s\nCOMMIT;\n" "$1" "${3:-}" "$2" |
    PGPASSWORD=rt psql -X -q -v ON_ERROR_STOP=1 -At "$RT_DSN" -f - 2>&1
}
# mkdoc <tenant> [human]: a doc D with its root R (locked to <human> if set)
mkdoc() {
  D=$(uuid) R=$(uuid)
  local lock=NULL; [[ -n "${2:-}" ]] && lock="'$2'"
  tx "$1" "INSERT INTO workspace_doc (id, tenant_id, title, restricted_to_human) VALUES ('$D', '$1', 'doc', $lock);
INSERT INTO workspace_doc_item (id, tenant_id, doc_id, parent_id, ord, title) VALUES ('$R', '$1', '$D', NULL, 1, 'root');" "${2:-}" >/dev/null ||
    { fail "mkdoc $1"; exit 1; }
}
SHA=$(printf 'a%.0s' $(seq 1 64))
TREE="'{\"r\": {\"p\": \"\", \"o\": 1, \"s\": \"$SHA\"}}'"
# ver <tenant> <doc> <no> [closed]: INSERT text of a version row, open or sealed
ver() {
  local closed="NULL, NULL"; [[ "${4:-}" == closed ]] && closed="now(), $TREE"
  echo "INSERT INTO workspace_doc_version (tenant_id, doc_id, version_no, actor, kind, start_doc_rev, end_doc_rev, doc_title, closed_at, tree)
VALUES ('$1', '$2', $3, 'HUM-1', 'edit', 0, 1, 'doc', $closed);"
}
snap() {
  echo "INSERT INTO workspace_doc_item_snap (tenant_id, doc_id, content_sha, title) VALUES ('$1', '$2', '$SHA', 'old') ON CONFLICT DO NOTHING;"
}
refused() {  # <label> <name> <sql> [tenant] [human]
  local out rc=0
  out="$(tx "${4:-t1}" "$3" "${5:-}")" || rc=$?
  if [[ $rc -ne 0 ]] && grep -q "$2" <<<"$out"; then
    pass "$1 refused: $2"; echo "    $(grep -m1 'ERROR' <<<"$out")"
  else fail "$1: want refused by $2, rc=$rc $out"; fi
}
committed() {  # <label> <sql> [tenant] [human]
  local out rc=0
  out="$(tx "${3:-t1}" "$2" "${4:-}")" || rc=$?
  [[ $rc -eq 0 ]] && pass "$1 committed" || fail "$1: want commit, rc=$rc $out"
}
count() {  # <tenant> <table> <doc> [human] -> rows the runtime login sees
  tx "$1" "SELECT count(*) FROM $2 WHERE doc_id = '$3';" "${4:-}" | tail -1
}
schema_sig() {
  q "SELECT md5(string_agg(x, '|' ORDER BY x)) FROM (
     SELECT 'c:' || table_name || '.' || column_name || ':' || data_type || ':' || is_nullable AS x FROM information_schema.columns WHERE table_name IN ('workspace_doc_version', 'workspace_doc_item_snap')
     UNION ALL SELECT 'k:' || conname || ':' || pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid IN ('workspace_doc_version'::regclass, 'workspace_doc_item_snap'::regclass)
     UNION ALL SELECT 'i:' || indexname || ':' || indexdef FROM pg_indexes WHERE tablename IN ('workspace_doc_version', 'workspace_doc_item_snap')
     UNION ALL SELECT 'p:' || tablename || '.' || policyname || ':' || permissive || ':' || cmd || ':' || coalesce(qual, '') || ':' || coalesce(with_check, '') FROM pg_policies WHERE tablename IN ('workspace_doc_version', 'workspace_doc_item_snap')
     UNION ALL SELECT 't:' || tgname || ':' || pg_get_triggerdef(oid) FROM pg_trigger WHERE tgrelid = 'workspace_doc_version'::regclass AND NOT tgisinternal
     UNION ALL SELECT 'f:' || p.proname || ':' || md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.proname IN ('workspace_doc_content_sha', 'workspace_doc_version_immutable')
     UNION ALL SELECT 'g:' || table_name || ':' || privilege_type FROM information_schema.role_table_grants WHERE grantee = 'spool_rt' AND table_name IN ('workspace_doc_version', 'workspace_doc_item_snap')) s"
}

echo "--- 0. idempotent re-apply, FORCE RLS"
before="$(schema_sig)"
PGPASSWORD=spool psql -X -q -v ON_ERROR_STOP=1 -1 "$OWNER_DSN" -c "SET LOCAL app.rls_scope = 'operator'" -f "$MIG" -f "${later[0]}" >/dev/null 2>"$T/reapply" &&
  grants && [[ "$(schema_sig)" == "$before" && -n "$before" ]] &&
  pass "$(basename "$MIG") (then $(basename "${later[0]}")) and runtime-grants.sql re-apply, schema signature unchanged ($before)" ||
  fail "re-apply: $(cat "$T/reapply") before=$before after=$(schema_sig)"
[[ "$(q "SELECT string_agg(relname || '=' || relrowsecurity::int || relforcerowsecurity::int, ',' ORDER BY relname) FROM pg_class WHERE relname IN ('workspace_doc_version', 'workspace_doc_item_snap')")" == workspace_doc_item_snap=11,workspace_doc_version=11 ]] &&
  pass "ENABLE + FORCE row level security on both tables" || fail "rls flags"
pols="$(q "SELECT string_agg(tablename || ':' || policyname || ':' || permissive, ',' ORDER BY tablename, policyname) FROM pg_policies WHERE tablename IN ('workspace_doc_version', 'workspace_doc_item_snap')")"
[[ "$pols" == "workspace_doc_item_snap:doc_item_snap_select_repo:PERMISSIVE,workspace_doc_item_snap:human_lock:RESTRICTIVE,workspace_doc_item_snap:operator_scope:PERMISSIVE,workspace_doc_item_snap:tenant_scope:PERMISSIVE,workspace_doc_version:doc_version_select_repo:PERMISSIVE,workspace_doc_version:human_lock:RESTRICTIVE,workspace_doc_version:operator_scope:PERMISSIVE,workspace_doc_version:read_only_member:RESTRICTIVE,workspace_doc_version:tenant_scope:PERMISSIVE" ]] &&
  pass "policies: tenant_scope, operator_scope, *_select_repo, human_lock and read_only_member (rdb 0422) RESTRICTIVE" || fail "policies: $pols"

echo "--- 1. workspace_doc_content_sha"
a1='{"z": {"y": [1, {"b": "ä", "a": "日本"}], "x": null}, "a": "öé"}'
a2='{"a": "öé", "z": {"x": null, "y": [1, {"a": "日本", "b": "ä"}]}}'
s1="$(q "SELECT workspace_doc_content_sha('Tïtle', E'line1\nline2 ✓', '$a1'::jsonb)")"
s2="$(q "SELECT workspace_doc_content_sha('Tïtle', E'line1\nline2 ✓', '$a2'::jsonb)")"
jt="$(q "SELECT '$a1'::jsonb::text")"
ext="$( { printf 'Tïtle\0line1\nline2 ✓\0'; printf '%s' "$jt"; } | sha256sum | cut -d' ' -f1)"
[[ "$s1" =~ ^[0-9a-f]{64}$ && "$s1" == "$s2" ]] && pass "reordered nested + Unicode attrs: one 64-hex sha ($s1)" || fail "sha: $s1 vs $s2"
[[ "$s1" == "$ext" ]] && pass "sha == sha256sum(title NUL body NUL attrs::text) outside Postgres" || fail "sha $s1 != external $ext ($jt)"
[[ "$(q "SELECT workspace_doc_content_sha('a', 'b', '{}')")" != "$(q "SELECT workspace_doc_content_sha('ab', '', '{}')")" ]] &&
  pass "the NUL separator splits title from body (a|b != ab|)" || fail "separator"
grep -qiE 'digest|pgcrypto' <<<"$(q "SELECT pg_get_functiondef('workspace_doc_content_sha'::regproc)")" &&
  fail "content_sha uses pgcrypto" || pass "content_sha uses built-in sha256, no digest()/pgcrypto"

echo "--- 2. refused by constraints"
mkdoc t1; D1=$D
refused "closed version with tree NULL" workspace_doc_version_open_closed \
  "INSERT INTO workspace_doc_version (tenant_id, doc_id, version_no, actor, kind, start_doc_rev, end_doc_rev, doc_title, closed_at) VALUES ('t1', '$D1', 1, 'a', 'edit', 0, 0, 'd', now());"
refused "open version with a tree" workspace_doc_version_open_closed \
  "INSERT INTO workspace_doc_version (tenant_id, doc_id, version_no, actor, kind, start_doc_rev, end_doc_rev, doc_title, tree) VALUES ('t1', '$D1', 1, 'a', 'edit', 0, 0, 'd', '{}');"
refused "closed version with an array tree" workspace_doc_version_open_closed \
  "INSERT INTO workspace_doc_version (tenant_id, doc_id, version_no, actor, kind, start_doc_rev, end_doc_rev, doc_title, closed_at, tree) VALUES ('t1', '$D1', 1, 'a', 'edit', 0, 0, 'd', now(), '[]');"
refused "a second open version" workspace_doc_version_one_open "$(ver t1 "$D1" 1) $(ver t1 "$D1" 2)"
refused "label without label_by" workspace_doc_version_label_audit \
  "INSERT INTO workspace_doc_version (tenant_id, doc_id, version_no, actor, kind, start_doc_rev, end_doc_rev, doc_title, label, label_at) VALUES ('t1', '$D1', 1, 'a', 'edit', 0, 0, 'd', 'v1', now());"
refused "kind 'import'" workspace_doc_version_kind_check \
  "INSERT INTO workspace_doc_version (tenant_id, doc_id, version_no, actor, kind, start_doc_rev, end_doc_rev, doc_title) VALUES ('t1', '$D1', 1, 'a', 'import', 0, 0, 'd');"
refused "content_sha not 64 hex" workspace_doc_item_snap_content_sha_check \
  "INSERT INTO workspace_doc_item_snap (tenant_id, doc_id, content_sha) VALUES ('t1', '$D1', 'abc');"
mkdoc t2; D2=$D
refused "cross-tenant version (t1 row, t2's doc)" workspace_doc_version_doc_fk "$(ver t1 "$D2" 1)"
refused "cross-tenant snapshot (t1 row, t2's doc)" workspace_doc_item_snap_doc_fk "$(snap t1 "$D2")"

echo "--- 3. the immutability trigger"
committed "open v1 + snapshot" "$(ver t1 "$D1" 1) $(snap t1 "$D1")"
committed "fold an edit into open v1" "UPDATE workspace_doc_version SET last_edit_at = now(), end_doc_rev = 2, edit_count = edit_count + 1 WHERE doc_id = '$D1' AND version_no = 1;"
refused "label on open v1 without label_by" workspace_doc_version_immutable \
  "UPDATE workspace_doc_version SET label = 'x', label_at = now() WHERE doc_id = '$D1' AND version_no = 1;"
committed "seal v1 (closed_at + tree, once)" "UPDATE workspace_doc_version SET closed_at = now(), tree = $TREE, summary = '{\"edits\": 2}' WHERE doc_id = '$D1' AND version_no = 1;"
refused "sealed v1: tree change" workspace_doc_version_immutable "UPDATE workspace_doc_version SET tree = '{}' WHERE doc_id = '$D1' AND version_no = 1;"
refused "sealed v1: edit_count change" workspace_doc_version_immutable "UPDATE workspace_doc_version SET edit_count = 9 WHERE doc_id = '$D1' AND version_no = 1;"
refused "sealed v1: reseal (closed_at change)" workspace_doc_version_immutable "UPDATE workspace_doc_version SET closed_at = now() - interval '1 day' WHERE doc_id = '$D1' AND version_no = 1;"
refused "sealed v1: version_no change" workspace_doc_version_immutable "UPDATE workspace_doc_version SET version_no = 7 WHERE doc_id = '$D1' AND version_no = 1;"
committed "sealed v1: name it" "UPDATE workspace_doc_version SET label = 'Draft', label_by = 'HUM-1', label_at = now() WHERE doc_id = '$D1' AND version_no = 1;"
committed "sealed v1: rename by another editor" "UPDATE workspace_doc_version SET label = 'Final', label_by = 'HUM-2', label_at = now() WHERE doc_id = '$D1' AND version_no = 1;"
refused "sealed v1: clear the label with label_by ''" workspace_doc_version_immutable \
  "UPDATE workspace_doc_version SET label = '', label_by = '', label_at = NULL WHERE doc_id = '$D1' AND version_no = 1;"
committed "sealed v1: clear the label, stamped" "UPDATE workspace_doc_version SET label = '', label_by = 'HUM-1', label_at = now() WHERE doc_id = '$D1' AND version_no = 1;"
[[ "$(count t1 workspace_doc_version "$D1")" == 1 ]] && pass "  v1 still there" || fail "  v1 count"

echo "--- 4. runtime grants"
refused "runtime DELETE on workspace_doc_version" 'permission denied' "DELETE FROM workspace_doc_version WHERE doc_id = '$D1';"
refused "runtime UPDATE on workspace_doc_item_snap" 'permission denied' "UPDATE workspace_doc_item_snap SET title = 'x' WHERE doc_id = '$D1';"
committed "snapshot re-insert ON CONFLICT DO NOTHING" "$(snap t1 "$D1")"
committed "delete the doc (versions and snapshots cascade)" "DELETE FROM workspace_doc WHERE id = '$D1';"
[[ "$(q "SET app.rls_scope = 'operator'; SELECT (SELECT count(*) FROM workspace_doc_version WHERE doc_id = '$D1') + (SELECT count(*) FROM workspace_doc_item_snap WHERE doc_id = '$D1')" | tail -1)" == 0 ]] &&
  pass "  0 version and snapshot rows left" || fail "  cascade left rows"

echo "--- 5. RLS"
mkdoc t1; DT=$D
committed "t1 version + snapshot" "$(ver t1 "$DT" 1 closed) $(snap t1 "$DT")"
[[ "$(count t1 workspace_doc_version "$DT")$(count t1 workspace_doc_item_snap "$DT")" == 11 ]] && pass "t1 reads its own (1, 1)" || fail "t1 own"
[[ "$(count t2 workspace_doc_version "$DT")$(count t2 workspace_doc_item_snap "$DT")" == 00 ]] && pass "t2 reads t1's: 0, 0" || fail "t2 reads t1"
[[ "$(count '' workspace_doc_version "$DT")$(count '' workspace_doc_item_snap "$DT")" == 00 ]] && pass "no tenant scope reads 0, 0 (fail closed)" || fail "no scope"
refused "t2 writes a t1 version" 'row-level security' "$(ver t1 "$DT" 2)" t2
mkdoc system; DS=$D
committed "system tenant version" "$(ver system "$DS" 1 closed)" system
[[ "$(count t1 workspace_doc_version "$DS")" == 1 ]] && pass "t1 reads the system tenant's version (doc_version_select_repo)" || fail "repo read"
mkdoc t1 HUM-1; DH=$D
committed "HUM-1's locked doc: version + snapshot" "$(ver t1 "$DH" 1 closed) $(snap t1 "$DH")" t1 HUM-1
human_lock_reads() {  # -> HUM-1 HUM-2 none operator, versions then snaps
  local v s
  v="$(count t1 workspace_doc_version "$DH" HUM-1)$(count t1 workspace_doc_version "$DH" HUM-2)$(count t1 workspace_doc_version "$DH")"
  s="$(count t1 workspace_doc_item_snap "$DH" HUM-1)$(count t1 workspace_doc_item_snap "$DH" HUM-2)$(count t1 workspace_doc_item_snap "$DH")"
  echo "$v/$s"
}
r="$(human_lock_reads)"
[[ "$r" == 100/100 ]] && pass "human_lock: HUM-1 reads 1, HUM-2 0, no human 0 (versions/snaps $r)" || fail "human_lock reads $r"
op="$(printf "BEGIN;\nSET LOCAL app.rls_scope = 'operator';\nSELECT count(*) FROM workspace_doc_version WHERE doc_id = '%s';\nCOMMIT;\n" "$DH" |
  PGPASSWORD=rt psql -X -q -At "$RT_DSN" -f - | tail -1)"
[[ "$op" == 0 ]] && pass "human_lock: operator scope reads 0 of the locked doc's versions" || fail "operator read $op"
q "CREATE ROLE spool_tblown LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD 'to'; GRANT SELECT ON workspace_doc TO spool_tblown; ALTER TABLE workspace_doc_version OWNER TO spool_tblown" >/dev/null
owner_reads() { PGPASSWORD=to psql -X -q -At "$TO_DSN" -c "SELECT count(*) FROM workspace_doc_version WHERE doc_id = '$DT'"; }
to="$(owner_reads)"
[[ "$to" == 0 ]] && pass "FORCE binds the (non-superuser) table owner: 0 of t1's rows without a scope" || fail "owner read $to"
q "ALTER TABLE workspace_doc_version NO FORCE ROW LEVEL SECURITY" >/dev/null
to="$(owner_reads)"
[[ "$to" == 1 ]] && pass "CONTROL NO FORCE: the table owner reads t1's row without a scope" || fail "CONTROL owner read $to"
q "ALTER TABLE workspace_doc_version FORCE ROW LEVEL SECURITY; ALTER TABLE workspace_doc_version OWNER TO spool" >/dev/null

echo "--- CONTROL: the guards removed"
mkdoc t1; DC=$D
committed "control doc: sealed v1 with a label" "$(ver t1 "$DC" 1 closed) UPDATE workspace_doc_version SET label = 'L', label_by = 'HUM-1', label_at = now() WHERE doc_id = '$DC';"
q "DROP TRIGGER workspace_doc_version_immutable ON workspace_doc_version" >/dev/null
committed "CONTROL trigger dropped: sealed tree change" "UPDATE workspace_doc_version SET tree = '{}' WHERE doc_id = '$DC';"
committed "CONTROL trigger dropped: label clear with label_by ''" "UPDATE workspace_doc_version SET label = '', label_by = '', label_at = NULL WHERE doc_id = '$DC';"
q "DROP POLICY human_lock ON workspace_doc_version; DROP POLICY human_lock ON workspace_doc_item_snap" >/dev/null
r="$(human_lock_reads)"
[[ "$r" == 111/111 ]] && pass "CONTROL human_lock dropped: HUM-2 and no-human read the locked doc's history ($r)" || fail "CONTROL human_lock $r"
q "GRANT DELETE ON workspace_doc_version TO spool_rt; GRANT UPDATE ON workspace_doc_item_snap TO spool_rt" >/dev/null
committed "CONTROL grants back: runtime UPDATE on a snapshot" "UPDATE workspace_doc_item_snap SET title = 'x' WHERE doc_id = '$DT';"
committed "CONTROL grants back: runtime DELETE of a version" "DELETE FROM workspace_doc_version WHERE doc_id = '$DT';"

(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
