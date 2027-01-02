#!/usr/bin/env bash
#------------------------------------------------------------------------------
# do_spl_backfill_delivery_repair (SPL-7540, after SPL-7368):
#   1. bad input is refused before any call: a bad TENANT_IDS, STAMPED_BEFORE,
#      BACKFILL_WINDOW_HOURS, BACKFILL_MAX or DRY_RUN
#   2. stubbed psql: the dry run sends no INSERT and reads under
#      default_transaction_read_only, values reach psql as -v variables only,
#      both statements run in the operator RLS scope, the env SA is the identity
#   3. a REAL throwaway Postgres migrated by the repo's migrations, as a
#      NON-superuser owner so FORCE row-level security binds: the dry run
#      counts per workspace and writes nothing; DRY_RUN=0 writes exactly the
#      rows the hub's back-fill sent (sent, acked) and the box's tail
#      (BoxTaskEnvelopes) then returns them; a box with no seat, a channel the
#      box was not seated in, an untagged reply, the box's own post, a post
#      after the stamp, an expired, an archived or an out-of-window row, a seat
#      rdb 0066 stamped, a seat stamped after STAMPED_BEFORE, a removed seat
#      and a locked box all get nothing; a live queued row stays queued;
#      BACKFILL_MAX keeps only the newest rows; a second run inserts 0
#   4. the cost, counted in processes (SPL-10288, run-loader.inc.sh): only the
#      run files in rl_init are sourced, none needed is missing
# gcloud is stubbed throughout and records every call.
# Red control (the commit body): drop the signed-channel clause from the owed
# rule and case 3 prints "FAIL: 3. an untagged reply gets no row".
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
T=$(mktemp -d)
PG_CTR=""
cleanup() { [[ -n "$PG_CTR" ]] && docker rm -fv "$PG_CTR" >/dev/null 2>&1; rm -rf "$T"; }
trap cleanup EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
# shellcheck source=run-loader.inc.sh
source "$TEST_DIR/run-loader.inc.sh"
rl_init "spl-backfill-delivery-repair"
command -v yq >/dev/null || { echo "SKIP: no yq"; exit 0; }

DEV_SA=csi-spl-dev@csi-spl-dev.iam.gserviceaccount.com
mkdir -p "$T/home/.gcp/.csi" "$T/stub"
printf '{"type":"service_account","client_email":"%s"}\n' "$DEV_SA" >"$T/home/.gcp/.csi/key-csi-spl-dev.json"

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
# psql: record PGOPTIONS, argv and stdin; answer $PSQL_COUNT for the count and
# $PSQL_INS for the insert. Case 3 (PG_DSN set) hands the call to the real one.
REAL_PSQL="$(command -v psql)"
cat >"$T/stub/psql" <<EOF
#!/usr/bin/env bash
[[ -n "\${PG_DSN:-}" ]] && exec "$REAL_PSQL" "\$@"
EOF
cat >>"$T/stub/psql" <<'EOF'
printf 'psql PGOPTIONS=[%s]' "${PGOPTIONS:-}" >>"$STUB_LOG"; printf ' [%s]' "$@" >>"$STUB_LOG"; echo >>"$STUB_LOG"
in="$(cat)"; printf '%s\n' "$in" >>"$T_STDIN"
if grep -q 'INSERT INTO deliveries' <<<"$in"; then echo INSERT-SENT >>"$STUB_LOG"; printf '%b' "${PSQL_INS:-}"; else printf '%b' "${PSQL_COUNT:-}"; fi
EOF
chmod +x "$T/stub/"*

# in_orc [VAR=val ...]: the action in a shell with the orc lib and the run files of rl_init,
# the proxy stubbed (PG_DSN set = a real local Postgres).
in_orc() {
  : >"$T/calls.log"; : >"$T/stdin"
  ( env -u CLOUDSDK_CONFIG -u ACCOUNT -u GCP_ACCOUNT -u DRY_RUN -u TENANT_IDS -u STAMPED_BEFORE -u BACKFILL_WINDOW_HOURS -u BACKFILL_MAX \
    HOME="$T/home" PATH="$T/stub:$PATH" STUB_LOG="$T/calls.log" T_STDIN="$T/stdin" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" \
    SPL_STATE_DIR="$T/state" SPOOL_ROOT="$T/spool" SPOOL_TEST=1 ENV=dev "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$RL_LOAD"
    spl_via_proxy() { echo "proxy-start as $GCP_ACCOUNT" >>"$STUB_LOG"; SPL_PROXY_DSN="${PG_DSN:-postgres://u:p@127.0.0.1:1/spool}" "$@"; }
    do_spl_backfill_delivery_repair' ) >"$T/out" 2>&1 </dev/null
}

# --- 1. input refused before any call -------------------------------------------------
refused() { # <label> <needle> <env assignments...>
  local label="$1" needle="$2"; shift 2
  in_orc DRY_RUN=0 "$@"; local rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q "$needle" "$T/out" \
    && pass "1. $label refused before any call" || fail "1. $label: rc=$rc $(cat "$T/out" "$T/calls.log")"
}
refused "a tenant with a quote"      "TENANT_ID must be a tenant slug" "TENANT_IDS=ws-a' or '1'='1"
refused "an upper-case tenant"       "TENANT_ID must be a tenant slug" 'TENANT_IDS=ws-a,WS_B'
refused "an unmatched quote"         "TENANT_ID must be a tenant slug" "TENANT_IDS=ws-a'"
refused "paired quotes"              "TENANT_ID must be a tenant slug" "TENANT_IDS='ws-a'"
refused "a comma only"               "TENANT_IDS ends in an empty item" 'TENANT_IDS=,'
refused "an empty item"              "TENANT_ID must be a tenant slug" 'TENANT_IDS=ws-a,,ws-b'
refused "blanks only"                "TENANT_IDS names no workspace"   'TENANT_IDS= '
refused "a bad item on line 2"       "TENANT_IDS must be one line"     $'TENANT_IDS=ws-a\nINVALID!'
refused "two lines of good items"    "TENANT_IDS must be one line"     $'TENANT_IDS=ws-a\nws-b'
refused "a leading newline"          "TENANT_IDS must be one line"     $'TENANT_IDS=\nws-a'
refused "a trailing comma"           "TENANT_IDS ends in an empty item" 'TENANT_IDS=ws-a,'
refused "a trailing comma and blank" "TENANT_IDS ends in an empty item" 'TENANT_IDS=ws-a, '
# a glob is never expanded: run in a dir whose file 'run' r* would match
mkdir -p "$T/globdir" && : >"$T/globdir/run"
cd "$T/globdir" || exit 1; refused "a glob" "TENANT_ID must be a tenant slug" 'TENANT_IDS=r*'; cd - >/dev/null || exit 1
refused "a date without a zone"      "STAMPED_BEFORE must be"          'STAMPED_BEFORE=2026-12-07 23:58'
refused "a window of 0 hours"        "BACKFILL_WINDOW_HOURS must be"   'BACKFILL_WINDOW_HOURS=0'
refused "a window with a unit"       "BACKFILL_WINDOW_HOURS must be"   'BACKFILL_WINDOW_HOURS=168h'
refused "a max of -1"                "BACKFILL_MAX must be"            'BACKFILL_MAX=-1'
refused "a bad DRY_RUN"              "DRY_RUN must be"                 'DRY_RUN=yes'

FUNC="$PROJ_ROOT/src/bash/run/spl-backfill-delivery-repair.func.sh"
other_writes="$(grep -E '^[^#]*(DELETE FROM|UPDATE |INSERT INTO|TRUNCATE) ' "$FUNC" | grep -v 'INSERT INTO deliveries')"
[[ -z "$other_writes" ]] && pass "1. deliveries is the only table the action writes, by INSERT only" || fail "1. another write: $other_writes"

# --- 2. stubbed psql ------------------------------------------------------------------
in_orc 'TENANT_IDS=ws-a,ws-b' 'PSQL_COUNT=ws-a|3|1|2\nws-b|1|0|1\n'; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK DRY_RUN 3 missing delivery row(s) in dev' "$T/out" && grep -qx 'ws-a|3|1|2' "$T/out" \
  && pass "2. the dry run prints the count per workspace and its sum" || fail "2. dry run: rc=$rc $(cat "$T/out")"
grep -q 'INSERT-SENT' "$T/calls.log" && fail "2. the dry run sent the insert" || pass "2. DRY_RUN (default) never sends the insert"
grep -qx "proxy-start as $DEV_SA" "$T/calls.log" && pass "2. it runs as the env SA $DEV_SA" || fail "2. identity: $(cat "$T/calls.log")"
grep -q 'PGOPTIONS=\[-c default_transaction_read_only=on\]' "$T/calls.log" \
  && pass "2. the count is READ ONLY in Postgres" || fail "2. count not read-only: $(cat "$T/calls.log")"
for v in 'tenants=ws-a ws-b' before=2026-12-07T23:58:00Z window_h=168 max=200; do
  grep -qF "[$v]" "$T/calls.log" && pass "2. -v $v" || fail "2. -v $v missing: $(cat "$T/calls.log")"
done
! grep -qE 'ws-a|2026-12-07' "$T/stdin" && pass "2. values reach psql as -v variables; the SQL holds only :'var' references" || fail "2. a value is spliced into the SQL"
in_orc DRY_RUN=0 'PSQL_COUNT=ws-a|3|1|2\n' 'PSQL_INS=ws-a|2\n'; rc=$?
[[ $rc -eq 0 ]] && grep -q 'INSERT-SENT' "$T/calls.log" && grep -q "OK inserted 2 back-fill delivery row(s) in dev ($DEV_SA)" "$T/out" \
  && pass "2. DRY_RUN=0 counts, inserts and reports what it inserted" || fail "2. real: rc=$rc $(cat "$T/out")"
[[ "$(grep -cx "SET LOCAL app.rls_scope = 'operator';" "$T/stdin")" == 2 ]] \
  && pass "2. count and insert both run in the operator RLS scope" || fail "2. scope: $(cat "$T/stdin")"

# --- 3. the SQL on a real, migrated Postgres --------------------------------------------
PG_IMAGE="${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}"
if ! command -v docker >/dev/null || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1 || [[ -z "$REAL_PSQL" ]]; then
  echo "SKIP: 3. no cached $PG_IMAGE image or no psql; the database part is not run"
  rl_check "4. the cost (SPL-10288)"
  echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions (database part skipped)"; exit 0; }
  echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
fi
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { fail "3. no go toolchain"; exit 1; }
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$T/spool" ./cmd/spool) || { fail "3. spool build"; exit 1; }
PG_CTR="spl-bdr-pg-$$"
docker run -d --rm --label "csi-spl.lane=${AGENT_ID:-${SPOOL_AGENT_ID:-}}" --pull never --name "$PG_CTR" \
  -e POSTGRES_USER=spool -e POSTGRES_PASSWORD=spool -e POSTGRES_DB=spool_hub -p 127.0.0.1::5432 "$PG_IMAGE" >/dev/null
# shellcheck source=pg-throwaway.inc.sh
source "$TEST_DIR/pg-throwaway.inc.sh"
PGPORT="$(pg_throwaway_port "$PG_CTR")" || exit 1
for _ in $(seq 1 60); do docker exec "$PG_CTR" pg_isready -U spool -d spool_hub -h 127.0.0.1 >/dev/null 2>&1 && break; sleep 0.5; done
SUPER_DSN="postgres://spool:spool@127.0.0.1:$PGPORT/spool_hub?sslmode=disable"
for _ in $(seq 1 60); do "$REAL_PSQL" -X -q "$SUPER_DSN" -c 'SELECT 1' >/dev/null 2>&1 && break; sleep 0.5; done
"$REAL_PSQL" -X -q -v ON_ERROR_STOP=1 "$SUPER_DSN" \
  -c "CREATE ROLE bdr_owner LOGIN NOSUPERUSER NOBYPASSRLS CREATEDB CREATEROLE PASSWORD 'owner'" \
  -c "CREATE DATABASE bdr OWNER bdr_owner" >/dev/null || { fail "3. create the owner role"; exit 1; }
DSN="postgres://bdr_owner:owner@127.0.0.1:$PGPORT/bdr?sslmode=disable"
"$T/spool" migrate --db "$DSN" --sql-dir "$APP_ROOT/csi-spl-rdb/src/sql/postgres/spool-hub" >/dev/null \
  || { fail "3. spool migrate as the non-superuser owner"; exit 1; }
q() { "$REAL_PSQL" -X -q -At -v ON_ERROR_STOP=1 "$DSN" -c 'BEGIN' -c "SET LOCAL app.rls_scope = 'operator'" -c "$1" -c 'COMMIT' | sed -n 1p; }

# The seats (T = stamp; times relative to now) and the rows of #laskut topic
# 1a.. as the hub stores them: env is the signed envelope, channel its column.
"$REAL_PSQL" -X -q -v ON_ERROR_STOP=1 "$DSN" >/dev/null <<'SQL' || { fail "3. seed"; exit 1; }
BEGIN;
SET LOCAL app.rls_scope = 'operator';
INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('ws-a', decode(repeat('01', 32), 'hex')), ('ws-b', decode(repeat('02', 32), 'hex'));
INSERT INTO channels (tenant_id, channel_id, name, created_by) VALUES
  ('ws-a', 'laskut', 'laskut', 'HUM-1'), ('ws-a', 'other', 'other', 'HUM-1'), ('ws-b', 'laskut', 'laskut', 'HUM-1');
CREATE TEMP TABLE c (k text, v timestamptz);
INSERT INTO c VALUES ('T', now() - interval '2 days');
INSERT INTO channel_subscriptions (tenant_id, channel_id, agent_id, box_id, subscribed_at, origin, backfilled_at)
SELECT x.tenant, x.ch, x.agent, x.box, x.sub, x.origin, x.bf FROM c, LATERAL (VALUES
  ('ws-a', 'laskut', 'c-1', 'box-desk', c.v - interval '1 minute', 'invite', c.v),
  ('ws-a', 'laskut', 'c-2', 'box-desk', c.v - interval '1 minute', 'invite', c.v),
  ('ws-a', 'laskut', 'c-3', 'box-old',  c.v - interval '1 minute', 'invite', c.v - interval '1 minute'),
  ('ws-a', 'laskut', 'c-4', 'box-new',  now() - interval '11 minutes', 'invite', now() - interval '10 minutes'),
  ('ws-a', 'laskut', 'c-5', 'box-lock', c.v - interval '1 minute', 'invite', c.v),
  ('ws-a', 'laskut', 'c-6', 'box-gone', c.v - interval '1 minute', 'removed', c.v),
  ('ws-b', 'laskut', 'c-7', 'box-b',    c.v - interval '1 minute', 'invite', c.v)
) AS x(tenant, ch, agent, box, sub, origin, bf) WHERE c.k = 'T';
INSERT INTO box_locks (tenant_id, box_id, lock_pubkey, box_pubkey, owners, version, signed_body, signature)
VALUES ('ws-a', 'box-lock', 'k', 'k', '{HUM-1}', 1, '{}', 's');
INSERT INTO messages (tenant_id, msg_id, task_id, ts, received_at, from_box, from_id, to_box, to_id, kind, body, msg,
                      env_sig, env, expires_at, channel, archived_at)
SELECT x.tenant, x.id::uuid, x.task::uuid, c.v + x.at, c.v + x.at, x.from_box, x.from_id, '', '', 'msg', '', '{}',
       x.sig, convert_to(x.env, 'UTF8'), coalesce(x.exp, c.v + interval '30 days'), x.ch,
       CASE WHEN x.archived THEN now() END
  FROM c, LATERAL (VALUES
  -- m1 root (has a live queued row for box-desk), m2 the go, m10 a later post
  ('ws-a', '00000000-0000-4000-8000-000000000001', '1a000000-0000-4000-8000-000000000000', interval '-30 minutes', 'box-wui', 'HUM-1', 's', '{"channel":"laskut","sig":"s"}', NULL::timestamptz, 'laskut', false),
  ('ws-a', '00000000-0000-4000-8000-000000000002', '1a000000-0000-4000-8000-000000000000', interval '-20 minutes', 'box-wui', 'HUM-1', 's', '{"channel":"laskut","sig":"s"}', NULL, 'laskut', false),
  ('ws-a', '00000000-0000-4000-8000-000000000010', '1a000000-0000-4000-8000-000000000000', interval '-10 minutes', 'box-wui', 'HUM-1', 's', '{"channel":"laskut","sig":"s"}', NULL, 'laskut', false),
  -- m3 a box reply that inherited the topic's channel: no signed tag
  ('ws-a', '00000000-0000-4000-8000-000000000003', '1a000000-0000-4000-8000-000000000000', interval '-15 minutes', 'box-x', 'c-9', 's', '{"sig":"s"}', NULL, 'laskut', false),
  -- m4 box-desk's own post, m5 posted after the stamp
  ('ws-a', '00000000-0000-4000-8000-000000000004', '1a000000-0000-4000-8000-000000000000', interval '-12 minutes', 'box-desk', 'c-1', 's', '{"channel":"laskut","sig":"s"}', NULL, 'laskut', false),
  ('ws-a', '00000000-0000-4000-8000-000000000005', '1a000000-0000-4000-8000-000000000000', interval '10 minutes', 'box-wui', 'HUM-1', 's', '{"channel":"laskut","sig":"s"}', NULL, 'laskut', false),
  -- m6 a channel box-desk was not seated in; m7 expired by now; m8 archived
  ('ws-a', '00000000-0000-4000-8000-000000000006', '2b000000-0000-4000-8000-000000000000', interval '-25 minutes', 'box-wui', 'HUM-1', 's', '{"channel":"other","sig":"s"}', NULL, 'other', false),
  ('ws-a', '00000000-0000-4000-8000-000000000007', '1a000000-0000-4000-8000-000000000000', interval '-25 minutes', 'box-wui', 'HUM-1', 's', '{"channel":"laskut","sig":"s"}', now() - interval '1 minute', 'laskut', false),
  ('ws-a', '00000000-0000-4000-8000-000000000008', '1a000000-0000-4000-8000-000000000000', interval '-24 minutes', 'box-wui', 'HUM-1', 's', '{"channel":"laskut","sig":"s"}', NULL, 'laskut', true),
  -- m9 the only row of a topic idle for 200 h before the stamp (out of the window)
  ('ws-a', '00000000-0000-4000-8000-000000000009', '3c000000-0000-4000-8000-000000000000', interval '-200 hours', 'box-wui', 'HUM-1', 's', '{"channel":"laskut","sig":"s"}', c.v + interval '30 days', 'laskut', false),
  -- m11 the unsigned row; m12 ws-b's go
  ('ws-a', '00000000-0000-4000-8000-000000000011', '1a000000-0000-4000-8000-000000000000', interval '-14 minutes', 'box-wui', 'HUM-1', '', '{"channel":"laskut"}', NULL, 'laskut', false),
  ('ws-b', '00000000-0000-4000-8000-000000000012', '4d000000-0000-4000-8000-000000000000', interval '-5 minutes', 'box-wui', 'HUM-2', 's', '{"channel":"laskut","sig":"s"}', NULL, 'laskut', false)
) AS x(tenant, id, task, at, from_box, from_id, sig, env, exp, ch, archived) WHERE c.k = 'T';
INSERT INTO deliveries (tenant_id, msg_id, to_box, state, expires_at)
VALUES ('ws-a', '00000000-0000-4000-8000-000000000001', 'box-desk', 'queued', now() + interval '1 day');
COMMIT;
SQL
BEFORE="$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)"
PGR=(PG_DSN="$DSN" "STAMPED_BEFORE=$BEFORE")
rows() { q "SELECT coalesce(string_agg(right(msg_id::text, 2) || '>' || to_box || ':' || state || ':' || (acked_at IS NOT NULL), ' ' ORDER BY to_box, msg_id), '') FROM deliveries"; }
# tail <tenant> <task> <box>: BoxTaskEnvelopes' rule (store/postgres.go), the msg_id tails.
tail_of() { q "SELECT coalesce(string_agg(right(m.msg_id::text, 2), ',' ORDER BY m.ts, m.msg_id), '') FROM messages m
  WHERE m.tenant_id = '$1' AND m.task_id = '$2' AND m.expires_at > now()
    AND (m.from_box = '$3' OR m.to_box = '$3' OR EXISTS (SELECT 1 FROM deliveries d
         WHERE d.tenant_id = m.tenant_id AND d.msg_id = m.msg_id AND d.to_box = '$3'))"; }
TASK=1a000000-0000-4000-8000-000000000000
START="$(rows)"
[[ "$(tail_of ws-a "$TASK" box-desk)" == "01,04" ]] && pass "3. before: box-desk's tail of the topic misses the go (01 queued, 04 its own)" \
  || fail "3. before: tail $(tail_of ws-a "$TASK" box-desk)"

in_orc "${PGR[@]}"; rc=$?
[[ $rc -eq 0 && "$(rows)" == "$START" ]] && grep -qx 'ws-a|3|1|2' "$T/out" && grep -qx 'ws-b|1|0|1' "$T/out" \
  && grep -q 'OK DRY_RUN 3 missing delivery row(s)' "$T/out" \
  && pass "3. the dry run counts per workspace (ws-a 3 seats, 1 locked, 2 missing; ws-b 1) and writes nothing" \
  || fail "3. dry run: rc=$rc rows=[$(rows)] $(cat "$T/out")"
! grep -qE '0000-4000|laskut|box-' "$T/out" && pass "3. the output names no message, channel or box" || fail "3. the output names a row: $(cat "$T/out")"

in_orc "${PGR[@]}" BACKFILL_MAX=2; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'ws-a|3|1|1' "$T/out" \
  && pass "3. BACKFILL_MAX=2 keeps the newest 2 rows of the seat (10, 04): 1 missing" || fail "3. max: rc=$rc $(cat "$T/out")"

in_orc "${PGR[@]}" DRY_RUN=0 TENANT_IDS=ws-a; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'ws-a|2' "$T/out" && grep -q 'OK inserted 2 back-fill delivery row(s)' "$T/out" \
  && pass "3. DRY_RUN=0 TENANT_IDS=ws-a inserts ws-a's 2 rows only" || fail "3. insert ws-a: rc=$rc $(cat "$T/out")"
want='01>box-desk:queued:false 02>box-desk:sent:true 10>box-desk:sent:true'
[[ "$(rows)" == "$want" ]] && pass "3. exactly the go and the later post, sent and acked; the live queued row stays queued" \
  || fail "3. rows: [$(rows)] want [$want]"
[[ "$(tail_of ws-a "$TASK" box-desk)" == "01,02,04,10" ]] && pass "3. after: box-desk's tail of the topic finds the go" \
  || fail "3. after: tail $(tail_of ws-a "$TASK" box-desk)"
[[ "$(q "SELECT count(*) FROM deliveries WHERE right(msg_id::text, 2) = '03'")" == 0 ]] && pass "3. an untagged reply gets no row" || fail "3. an untagged reply gets no row"
[[ "$(q "SELECT count(*) FROM deliveries WHERE right(msg_id::text, 2) IN ('05','06','07','08','09','11')")" == 0 ]] \
  && pass "3. no row for a post after the stamp, another channel, an expired, archived, out-of-window or unsigned row" || fail "3. a filtered row got one: $(rows)"
[[ -z "$(tail_of ws-a 2b000000-0000-4000-8000-000000000000 box-desk)" && -z "$(tail_of ws-a "$TASK" box-two)" ]] \
  && pass "3. box-desk still reads nothing of #other; box-two (no seat) reads nothing of #laskut" || fail "3. widened: $(rows)"
[[ "$(q "SELECT count(*) FROM deliveries WHERE to_box IN ('box-old','box-new','box-lock','box-gone')")" == 0 ]] \
  && pass "3. no row for a 0066-stamped, a too-new, a locked or a removed seat" || fail "3. a skipped seat got a row: $(rows)"

in_orc "${PGR[@]}" DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'ws-b|1' "$T/out" && ! grep -q '^ws-a|' <<<"$(sed -n '/^workspace|inserted/,$p' "$T/out")" \
  && pass "3. a run over every workspace adds ws-b's row and nothing more in ws-a" || fail "3. all: rc=$rc $(cat "$T/out")"
in_orc "${PGR[@]}" DRY_RUN=0; rc=$?
AFTER="$(rows)"
[[ $rc -eq 0 ]] && grep -q 'OK inserted 0 back-fill delivery row(s)' "$T/out" && grep -qx 'ws-a|3|1|0' "$T/out" \
  && pass "3. a second run inserts 0 and counts 0 missing" || fail "3. second run: rc=$rc $(cat "$T/out")"
[[ "$(rows)" == "$AFTER" ]] && pass "3. the second run changed nothing" || fail "3. second run changed rows"

rl_check "4. the cost (SPL-10288)"

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
