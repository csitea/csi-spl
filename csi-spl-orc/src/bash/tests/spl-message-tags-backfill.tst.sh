#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_message_tags_backfill (spec 212 row M2b, SPL-9439) tags the
#          existing messages of one workspace with the issues they name, once,
#          and takes that back. Part A stubs the cloud and the binary; part B
#          runs the real binary on a throwaway Postgres (hub-live-stack.sh;
#          SKIP with no initdb and no cached postgres image).
#   A1. a missing or bad WORKSPACE, MESSAGE_TAGS_CMD, _BATCH, _AFTER and
#       DRY_RUN are each refused before any DB call
#   A2. DRY_RUN defaults to 1 (no --write); the lobby is the cnf's; the DSN
#       is in the binary's environment, never its argv or the log
#   A3. DRY_RUN=0 passes --write; undo passes --undo and no --lobby
#   A4. a stopped run fails and names the cursor of its last committed batch
#   A5. a binary without the verb is refused before any DB call
#   B1. a dry run counts and writes nothing; B2. a run tags, stopped after its
#       first batch it resumes from the cursor it printed; B3. a second run
#       adds nothing; B4. the undo takes back every back-filled tag
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/spl-message-tags-backfill.func.sh"
ID=00000000-0000-4000-8000-000000000009
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

# runp <DRY_RUN> [VAR=val ...]: the action's DB step on $DSN, the real binary
runp() {
  local dry="$1"; shift
  env FUNC="$FUNC" SPL_MT_BIN="$BIN" SPL_MT_LOBBY=none SPL_MT_DRY="$dry" SPL_PROXY_DSN="$DSN" ENV=dev WORKSPACE=tb "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$FUNC"
    _spl_message_tags_run' >"$T/o" 2>&1
}

part_b() {
  local n after
  DSN="$SPOOL_TEST_PG_DSN"
  q() { psql -X -q -v ON_ERROR_STOP=1 -At "$DSN" -c "BEGIN; SET LOCAL app.rls_scope = 'operator'; $1; COMMIT"; }
  links() { q "SELECT count(*) FROM topic_tag_links WHERE tenant_id = 'tb' AND source = 'auto_issue_backfill'"; }
  q "INSERT INTO tenants (tenant_id, root_pubkey) VALUES ('tb', decode(repeat('00', 32), 'hex'));
     INSERT INTO issue_counters (tenant_id, prefix, last_number) VALUES ('tb', 'SPL', 1);
     INSERT INTO issues (tenant_id, number, title, task_id, created_by, updated_by) VALUES ('tb', 1, 'i', '$ID', 'HUM-1', 'HUM-1');
     INSERT INTO issue_discussions (tenant_id, number, task_id, linked_by) VALUES ('tb', 1, '$ID', 'HUM-1');
     INSERT INTO messages (tenant_id, msg_id, task_id, ts, from_box, from_id, to_box, to_id, kind, body, msg, env, env_sig, received_at, expires_at)
       SELECT 'tb', gen_random_uuid(), gen_random_uuid(), now() + g * interval '1 second', 'b', 'c-1', 'b', 'c-2', 'note',
         CASE WHEN g < 6 THEN 'SPL-1' ELSE 'no key' END, '{}', '{}', '\\x00', now(), now() + interval '1 day' FROM generate_series(1, 7) g" >/dev/null ||
    { fail "B. seed"; return; }

  runp 1 && grep -q 'OK DRY_RUN dev tb run: messages read=7 to tag=5 tags=5 ' "$T/o" && [[ "$(links)" == 0 ]] &&
    pass "B1. the dry run counts 7 read, 5 to tag, and writes nothing" || fail "B1. $(cat "$T/o")"

  # A wrapper that ends the verb once its first batch is told: a real stop.
  printf '#!/usr/bin/env bash\n%q "$@" 2> >(while IFS= read -r l; do echo "$l" >&2; [[ "$l" != progress* ]] || exit; done)\nexit 1\n' "$BIN" >"$T/stopper"
  chmod +x "$T/stopper"
  BIN="$T/stopper" runp 0 MESSAGE_TAGS_BATCH=2 MESSAGE_TAGS_AFTER=
  after="$(sed -n 's/.*MESSAGE_TAGS_AFTER=\([^ ]*\)$/\1/p' "$T/o")"
  [[ "$after" == 20*Z,* ]] && pass "B2. the stopped run names its cursor" || fail "B2. stop: $(cat "$T/o")"
  runp 0 MESSAGE_TAGS_BATCH=2 MESSAGE_TAGS_AFTER="$after" && grep -q 'OK dev tb run committed: ' "$T/o" && [[ "$(links)" == 5 ]] &&
    pass "B2. and goes on from there: 5 tags" || fail "B2. resume: $(links) links, $(cat "$T/o")"

  runp 0 && grep -q 'messages read=7 to tag=0 tags=0 ' "$T/o" && [[ "$(links)" == 5 ]] &&
    pass "B3. a second run adds nothing" || fail "B3. $(cat "$T/o")"

  runp 1 MESSAGE_TAGS_CMD=undo && n="$(links)" && [[ "$n" == 5 ]] && grep -q 'DRY_RUN dev tb undo: back-filled tags=5;' "$T/o" &&
    runp 0 MESSAGE_TAGS_CMD=undo && grep -q 'undo committed: back-filled tags=5 ' "$T/o" && [[ "$(links)" == 0 ]] &&
    pass "B4. the undo counts, then takes back, 5 tags" || fail "B4. $(links) links, $(cat "$T/o")"
}

if [[ "${1:-}" == part-b ]]; then
  part_b
  exit $((fails > 0))
fi

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# A ---------------------------------------------------------------------------
# A stub spool: `help` lists the verb (unless STUB_NO_VERB); the verb records
# its argv and DSN, tells one batch, then ends well or (STUB_STOP) does not.
cat >"$T/spool" <<'SH'
#!/usr/bin/env bash
if [[ "$1" == help ]]; then [[ -n "${STUB_NO_VERB:-}" ]] || echo "  message-tags-backfill  tag ..."; exit 0; fi
echo "argv $*" >>"$STUB_CALLS"
echo "env_dsn=${SPOOL_HUB_DB_DSN:-<none>}" >>"$STUB_CALLS"
r='{"batches":1,"read":500,"messages":9,"tags":11,"links":11,"after_ts":"2026-12-01T10:00:00.5Z","after_id":"00000000-0000-4000-8000-000000000009"}'
echo "progress $r" >&2
[[ -z "${STUB_STOP:-}" ]] || { echo "spool: context canceled" >&2; exit 1; }
echo "$r"
SH
chmod +x "$T/spool"
printf 'env:\n  hub:\n    env:\n      SPOOL_HUB_LOBBY_TASK_ID: "%s"\n' "$ID" >"$T/cnf.yaml"

# runa [VAR=val ...]: the action with the cloud stubbed
runa() {
  : >"$T/calls"
  env -u DRY_RUN -u MESSAGE_TAGS_CMD -u MESSAGE_TAGS_AFTER -u MESSAGE_TAGS_BATCH FUNC="$FUNC" T="$T" STUB_CALLS="$T/calls" \
    MESSAGE_TAGS_SPOOL="$T/spool" ENV=prd WORKSPACE=t1 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "${FUNC%/src/bash/run/*}/lib/bash/funcs/spl-cloud-cnf.func.sh"
    do_require_bin() { return 0; }
    do_spl_cloud_cnf() { SPL_CNF="$T/cnf.yaml"; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa@example.com; }
    do_gcp_require_live_account() { return 0; }
    spl_via_proxy() { echo "proxy $*" >>"$T/calls"; SPL_PROXY_DSN="postgres://u:s3cret@127.0.0.1:1/db" "$@"; }
    source "$FUNC"
    do_spl_message_tags_backfill' >"$T/o" 2>"$T/e"
}

for bad in WORKSPACE= "WORKSPACE=t 1" "WORKSPACE=--undo" MESSAGE_TAGS_CMD=redo MESSAGE_TAGS_BATCH=0 MESSAGE_TAGS_BATCH=501 MESSAGE_TAGS_BATCH=5x \
           MESSAGE_TAGS_AFTER=2026-12-01T10:00:00Z "MESSAGE_TAGS_AFTER=2026-12-01T10:00:00Z,$ID,x" DRY_RUN=2; do
  runa "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && pass "A1. $bad refused before any DB call" || fail "A1. $bad: rc=$rc $(cat "$T/calls" "$T/e")"
done
runa MESSAGE_TAGS_CMD=undo "MESSAGE_TAGS_AFTER=2026-12-01T10:00:00Z,$ID"; rc=$?
[[ $rc -ne 0 && ! -s "$T/calls" ]] && pass "A1. a cursor for an undo refused" || fail "A1. undo cursor: rc=$rc"

runa; rc=$?
[[ $rc -eq 0 ]] && grep -qx "argv message-tags-backfill --tenant t1 --batch 500 --lobby $ID" "$T/calls" &&
  grep -q 'OK DRY_RUN prd t1 run: messages read=500 to tag=9 tags=11 batches=1; nothing written' "$T/e" &&
  pass "A2. DRY_RUN defaults to 1: no --write; the lobby is the cnf's" || fail "A2. rc=$rc $(cat "$T/calls" "$T/e")"
grep -qx 'env_dsn=postgres://u:s3cret@127.0.0.1:1/db' "$T/calls" && ! grep '^argv' "$T/calls" | grep s3cret >/dev/null &&
  ! grep -q s3cret "$T/e" "$T/o" && pass "A2. the DSN is in the environment only" || fail "A2. dsn: $(cat "$T/calls" "$T/e")"

runa DRY_RUN=0 "MESSAGE_TAGS_AFTER=2026-12-01T10:00:00.123456Z,$ID" MESSAGE_TAGS_BATCH=50; rc=$?
[[ $rc -eq 0 ]] && grep -qx "argv message-tags-backfill --tenant t1 --batch 50 --lobby $ID --after 2026-12-01T10:00:00.123456Z,$ID --write" "$T/calls" &&
  grep -q 'OK prd t1 run committed: ' "$T/e" && pass "A3. DRY_RUN=0 passes --write, the cursor and the batch" || fail "A3. rc=$rc $(cat "$T/calls" "$T/e")"
runa DRY_RUN=0 MESSAGE_TAGS_CMD=undo; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'argv message-tags-backfill --tenant t1 --batch 500 --undo --write' "$T/calls" &&
  pass "A3. undo passes --undo, no --lobby" || fail "A3. undo: rc=$rc $(cat "$T/calls" "$T/e")"

runa DRY_RUN=0 STUB_STOP=1; rc=$?
[[ $rc -ne 0 ]] && grep -q "Continue with the same command and MESSAGE_TAGS_AFTER=2026-12-01T10:00:00.5Z,$ID\$" "$T/e" &&
  grep -q 'WARN spool: context canceled' "$T/e" && pass "A4. a stopped run fails and names its cursor" || fail "A4. rc=$rc $(cat "$T/e")"

runa STUB_NO_VERB=1; rc=$?
[[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q 'has no message-tags-backfill verb' "$T/e" &&
  pass "A5. a binary without the verb is refused before any DB call" || fail "A5. rc=$rc $(cat "$T/calls" "$T/e")"

# B ---------------------------------------------------------------------------
if ! command -v psql >/dev/null || { ! ls /usr/lib/postgresql/*/bin/initdb >/dev/null 2>&1 &&
     ! docker image inspect "${SPOOL_TEST_PG_IMAGE:-postgres:16-alpine}" >/dev/null 2>&1; }; then
  echo "SKIP: part B, no psql, or no initdb and no cached postgres image"
else
  export GOFLAGS="-mod=mod -trimpath" GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
  # shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
  source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
  spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
  export T BIN="$T/spool-real"
  (cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$BIN" ./cmd/spool) || { fail "spool build"; exit 1; }
  HUB_LIVE_BIN="$BIN" bash "$APP_ROOT/csi-spl-api/src/bash/hub-live-stack.sh" bash "$TEST_DIR/${0##*/}" part-b || fail "part B"
fi

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
