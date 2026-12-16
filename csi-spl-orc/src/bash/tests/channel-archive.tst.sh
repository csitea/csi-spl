#!/usr/bin/env bash
#------------------------------------------------------------------------------
# do_spl_channel_archive (SPL-8259, the operator twin of the hub's
# ArchiveChannel, rdb 0092):
#   1. bad input and a default or reserved channel are refused before any call
#   2. DRY_RUN (default) runs as the env's project SA, reads the row in a
#      READ ONLY transaction, prints it, and sends no write
#   3. DRY_RUN=0 stamps the channel and its cards in one transaction, in the
#      tenant's RLS scope; values reach psql as -v variables (never spliced
#      into the SQL); the DSN is never printed
#   4. refused at the read: a non-HUM creator, a topic linking an open issue,
#      a missing channel; an archived channel is a no-op that says so
#   5. a write that matched no row (changed since the read) is a FATAL
# gcloud and psql are stubbed and record every call (CONTROL: an absent call
# means "not made", not "not recorded").
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v yq >/dev/null || { echo "SKIP: no yq"; exit 0; }

DEV_SA=csi-spl-dev@csi-spl-dev.iam.gserviceaccount.com
DSN_PW="pw$RANDOM$RANDOM"
mkdir -p "$T/home/.gcp/.csi" "$T/stub"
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
# psql: record argv and stdin; a READ ONLY script answers $PSQL_READ, a
# write answers $PSQL_WRITE
cat >"$T/stub/psql" <<'EOF'
#!/usr/bin/env bash
printf 'psql' >>"$STUB_LOG"; printf ' [%s]' "$@" >>"$STUB_LOG"; echo >>"$STUB_LOG"
in="$(cat)"; printf '%s\n' "$in" >>"$T_STDIN"
if grep -q 'BEGIN READ ONLY' <<<"$in"; then
  echo "write-less read" >>"$STUB_LOG"
  printf '%s\n' "${PSQL_READ-row | t1 | old-probe | HUM-4 | archived_at=- | cards=3 | open_issues=0}"
else
  echo "write" >>"$STUB_LOG"
  printf '%s\n' "${PSQL_WRITE-archived | channels=1 | cards=3}"
fi
EOF
chmod +x "$T/stub/"*

in_orc() {
  local snip="$1"; shift
  : >"$T/calls.log"; : >"$T/stdin"
  env -u CLOUDSDK_CONFIG -u ACCOUNT -u GCP_ACCOUNT -u ARCHIVED_BY HOME="$T/home" PATH="$T/stub:$PATH" STUB_LOG="$T/calls.log" T_STDIN="$T/stdin" \
    PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state" ENV=dev SNIPPET="$snip" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    spl_sql_proxy_start() { SPL_PROXY_PORT=1; echo "proxy-start as $GCP_ACCOUNT" >>"$STUB_LOG"; }
    spl_sql_proxy_stop() { echo proxy-stop >>"$STUB_LOG"; }
    eval "$SNIPPET"' >"$T/out" 2>&1 </dev/null
}

G=(TENANT_ID=t1 CHANNEL=old-probe)

# --- 1. input ---------------------------------------------------------------------------
for bad in "CHANNEL=old-probe' or '1'='1" 'CHANNEL=Old' 'CHANNEL=' 'TENANT_ID=T 1' 'TENANT_ID=' 'DRY_RUN=yes' \
  "ARCHIVED_BY=x' or '1" 'CHANNEL=lobby' 'CHANNEL=general' 'CHANNEL=alerts' 'CHANNEL=feedback' 'CHANNEL=public' \
  'CHANNEL=scheduled-runs' 'CHANNEL=issues' 'CHANNEL=tasks'; do
  in_orc do_spl_channel_archive "${G[@]}" DRY_RUN=0 "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls.log" ]] && pass "1. $bad refused before any call" || fail "1. $bad: rc=$rc $(cat "$T/out")"
done

# --- 2. dry run -------------------------------------------------------------------------
in_orc do_spl_channel_archive "${G[@]}"; rc=$?
[[ $rc -eq 0 ]] && grep -qx "proxy-start as $DEV_SA" "$T/calls.log" && grep -q 'write-less read' "$T/calls.log" \
  && ! grep -qx 'write' "$T/calls.log" && grep -q 'DRY_RUN would archive t1 #old-probe' "$T/out" \
  && grep -q 'row | t1 | old-probe | HUM-4 | archived_at=- | cards=3' "$T/out" \
  && pass "2. DRY_RUN: runs as $DEV_SA, prints the row, sends no write" || fail "2. dry: rc=$rc $(cat "$T/out" "$T/calls.log")"
grep -qx 'BEGIN READ ONLY;' "$T/stdin" && ! grep -q 'UPDATE' "$T/stdin" \
  && pass "2. DRY_RUN's one script is READ ONLY and holds no UPDATE" || fail "2. dry script: $(cat "$T/stdin")"

# --- 3. real archive --------------------------------------------------------------------
in_orc do_spl_channel_archive "${G[@]}" DRY_RUN=0 ARCHIVED_BY=c-204; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'write' "$T/calls.log" && grep -q 'archived (.*channels=1 | cards=3' "$T/out" \
  && pass "3. DRY_RUN=0 archives and prints the counts" || fail "3. real: rc=$rc $(cat "$T/out" "$T/calls.log")"
grep -q '\[tenant=t1\]' "$T/calls.log" && grep -q '\[channel=old-probe\]' "$T/calls.log" && grep -q '\[by=c-204\]' "$T/calls.log" \
  && ! grep -qE 'old-probe|c-204' "$T/stdin" \
  && pass "3. values reach psql as -v variables; the SQL holds only :'var' references" || fail "3. vars: $(cat "$T/calls.log")"
[[ "$(grep -cx "SET LOCAL app.tenant_id = :'tenant';" "$T/stdin")" -eq 2 ]] && pass "3. read and write run in the tenant's RLS scope" || fail "3. no tenant RLS scope"
grep -q "UPDATE channels SET archived_at = now(), archived_by = :'by'" "$T/stdin" \
  && grep -q "UPDATE messages m SET archived_at = now(), archived_by = :'by'" "$T/stdin" \
  && grep -q "AND archived_at IS NULL AND created_by LIKE 'HUM-%'" "$T/stdin" \
  && pass "3. one transaction stamps the channel and its cards at the same now(), guarded as the read" || fail "3. statement: $(cat "$T/stdin")"
in_orc do_spl_channel_archive "${G[@]}" DRY_RUN=0; grep -q '\[by=operator\]' "$T/calls.log" \
  && pass "3. ARCHIVED_BY defaults to operator" || fail "3. default by: $(cat "$T/calls.log")"
grep -qF "$DSN_PW" "$T/out" "$T/calls.log" && fail "3. the DSN password leaked" || pass "3. the DSN password is in neither output nor argv"

# --- 4. refusals at the read ------------------------------------------------------------
in_orc do_spl_channel_archive "${G[@]}" DRY_RUN=0 PSQL_READ='row | t1 | old-probe | hub | archived_at=- | cards=0 | open_issues=0'; rc=$?
[[ $rc -ne 0 ]] && ! grep -qx 'write' "$T/calls.log" && grep -q "created by 'hub', not a HUM-" "$T/out" \
  && pass "4. a channel not created by a HUM-* is refused, no write" || fail "4. non-HUM: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_archive "${G[@]}" DRY_RUN=0 PSQL_READ='row | t1 | old-probe | HUM-4 | archived_at=- | cards=2 | open_issues=1'; rc=$?
[[ $rc -ne 0 ]] && ! grep -qx 'write' "$T/calls.log" && grep -q 'link open issues' "$T/out" \
  && pass "4. a channel whose topics link an open issue is refused, no write" || fail "4. open issue: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_archive "${G[@]}" DRY_RUN=0 PSQL_READ=''; rc=$?
[[ $rc -ne 0 ]] && ! grep -qx 'write' "$T/calls.log" && grep -q 'no such channel' "$T/out" \
  && pass "4. a missing channel is refused, no write" || fail "4. missing: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_archive "${G[@]}" DRY_RUN=0 PSQL_READ='row | t1 | old-probe | HUM-4 | archived_at=2026-12-16 21:00:00+00 | cards=0 | open_issues=0'; rc=$?
[[ $rc -eq 0 ]] && ! grep -qx 'write' "$T/calls.log" && grep -q 'already archived' "$T/out" \
  && pass "4. an archived channel is a no-op that says so" || fail "4. archived: rc=$rc $(cat "$T/out")"

# --- 5. the row changed between read and write -----------------------------------------
in_orc do_spl_channel_archive "${G[@]}" DRY_RUN=0 PSQL_WRITE='archived | channels=0 | cards=0'; rc=$?
[[ $rc -ne 0 ]] && grep -q 'changed since the read, nothing archived' "$T/out" \
  && pass "5. a write that matched no row is a FATAL" || fail "5. raced: rc=$rc $(cat "$T/out")"

# --- identity: never the owner account -------------------------------------------------
in_orc do_spl_channel_archive "${G[@]}" GCP_SA_KEY_FILE="$T/nokey.json" HOME="$T/nohome"; rc=$?
[[ $rc -ne 0 ]] && ! grep -qE '^(psql|proxy-start)' "$T/calls.log" && pass "2. no SA key: refused, no proxy, no psql" || fail "2. no key: rc=$rc $(cat "$T/calls.log")"

echo "channel-archive: $fails failure(s)"
[[ $fails -eq 0 ]]
