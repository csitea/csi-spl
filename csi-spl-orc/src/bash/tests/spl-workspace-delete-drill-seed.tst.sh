#!/usr/bin/env bash
# shellcheck disable=SC2319 # ok reads the $? of the condition before it, on purpose
# shellcheck disable=SC2016 # the runner's snippet expands in the child shell, on purpose
#------------------------------------------------------------------------------
# Purpose: do_spl_workspace_delete_drill_seed (spec 203 row B8, SPL-9513),
#          offline. gcloud is a stub program over a list of objects, the
#          account, the DB proxy and the desk are stub functions; each call
#          writes a CALL line. The SQL itself runs on a real Postgres in
#          spl-workspace-delete-drill-seed-pg.tst.sh.
#   1. the dry run is the default: exit 0, no call at all
#   2. the live run: the rows, the public export row with the owner's login,
#      the objects under this workspace's names only, the desk; in that order
#   3. refused with no call: ENV=prd in every form, any other ENV, any
#      workspace but e2e-del-<8 hex>, no root key, bad values
#   4. a step that fails, or a store that counts 0, stops it and is named
#   5. RED CONTROLS: a guard taken out of a copy, and the same check fails
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
ACTION="$PROJ_ROOT/src/bash/run/spl-workspace-delete-drill-seed.func.sh"
WS=e2e-del-0a1b2c3d
export LOG="$T/log" OBJ="$T/objects" R="$PROJ_ROOT" CNF="$T/dev.env.yaml" KEY="$T/root.json"
mkdir -p "$T/bin"; echo '{}' >"$KEY"
cat >"$CNF" <<'Y'
env:
  steps:
    050-gcs-files: { files_bucket_name: b-files }
    051-gcs-docs: { docs_bucket_name: b-docs }
    052-gcs-workspace-docs: { bucket_prefix: b-ws- }
    053-gcs-public-dataset: { public_bucket_name: b-pub, staging_bucket_name: b-stg }
Y
cat >"$T/bin/gcloud" <<'S'
#!/usr/bin/env bash
u=""; for a in "$@"; do [[ "$a" != gs://* ]] || u="$a"; done
[[ "$*" == *"--account=sa-dev"* ]] || { echo "ERROR: no account" >&2; exit 9; }
case "$*" in
  "storage cp"*)
    echo "CALL cp $u" >>"$LOG"
    [[ -z "${BAD_CP:-}" || "$u" != *"$BAD_CP"* ]] || { echo "ERROR: 403" >&2; exit 1; }
    if [[ -n "${NO_VERSIONS:-}" ]] && grep -F "$u#" "$OBJ" >/dev/null; then exit 0; fi
    echo "$u#$(($(wc -l <"$OBJ") + 1))" >>"$OBJ" ;;
  "storage ls"*)
    o="$(P="${u%\*\*}" awk 'index($0, ENVIRON["P"]) == 1' "$OBJ")"
    [[ -n "$o" ]] || { echo "ERROR: One or more URLs matched no objects." >&2; exit 1; }
    if [[ "$*" == *--all-versions* ]]; then printf '%s\n' "$o"; else sed 's/#.*//' <<<"$o" | sort -u; fi ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac
S
chmod +x "$T/bin/gcloud"

# act <action file> [VAR=value]... - the action in a fresh shell with only
# these vars; sets rc, the output is in $T/out
act() {
  local file="$1"; shift
  : >"$LOG"; : >"$OBJ"
  env -u ENV -u TENANT_ID -u DRY_RUN -u AGENT_ID -u DRILL_DESK -u DRILL_AGENT -u DRILL_REPO -u ROOT_KEY_JSON -u OWNER_GO \
    PATH="$T/bin:$PATH" F="$file" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    # only what the action uses: 60 runs of every library took over a minute
    for f in lib/bash/funcs/{require-bin,spl-cloud-cnf,spl-workspace-gcs-purge} src/bash/run/spl-public-dataset-publish; do source "$R/$f.func.sh"; done
    source "$F"
    do_spl_cloud_cnf() { echo "CALL cnf" >>"$LOG"; SPL_CNF="$CNF"; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa-dev; }
    do_gcp_require_live_account() { :; }
    do_spl_cloud_dispatch() { echo "$3"; }
    spl_via_proxy() {
      local t what=rows
      case "$4" in *spool_workspace_table_counts*) what=counts ;; "INSERT INTO public_export_workspace"*) what=export ;; esac
      echo "CALL db $(spl_read_dsn) $what" >>"$LOG"
      [[ "$what" != "${BAD_DB:-}" ]] || { echo "ERROR: boom"; return 3; }
      for t in $(_spl_wdds_tables); do echo "wdds-count $t $([[ "$t" == "${ZERO:-}" ]] && echo 0 || echo 10)"; done
      echo wdds-end
    }
    do_spl_desk_up() { echo "CALL desk $TENANT_ID $DESK_BOX $DESK_AGENT $DESK_NOTIFY_CMD $DRY_RUN" >>"$LOG"; [[ -z "${BAD_DESK:-}" ]]; }
    do_spl_workspace_delete_drill_seed' >"$T/out" 2>&1 </dev/null
  rc=$?
}
ok() { if (($2 == 0)); then pass "$1"; else fail "$1: rc=$rc $(tail -4 "$T/out" | tr '\n' ';') calls: $(tr '\n' ';' <"$LOG")"; fi; }
live() { local f="$1"; shift; act "$f" ENV=dev TENANT_ID="$WS" ROOT_KEY_JSON="$KEY" DRY_RUN=0 "$@"; }
# refused <text of the FATAL line>: exit 1, that reason, and not one call
refused() { ((rc == 1)) && grep -F "FATAL $1" "$T/out" >/dev/null && [[ ! -s "$LOG" ]]; }

act "$ACTION" ENV=dev TENANT_ID="$WS"
[[ $rc == 0 && ! -s "$LOG" ]] && grep -F 'OK DRY_RUN nothing was touched' "$T/out" >/dev/null; ok "1. the default is a dry run with no call" $?

live "$ACTION" AGENT_ID=c-777
sha="$(printf 'deletion drill %s\n' "$WS" | sha256sum | cut -d' ' -f1)" uu='[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}'
cat >"$T/want" <<W
^CALL cnf\$
^CALL db runtime rows\$
^CALL db owner export\$
^CALL db runtime counts\$
^CALL cp gs://b-files/t/$WS/files/$sha\$
^CALL cp gs://b-files/tmp/$WS/drill\$
^CALL cp gs://b-docs/\.edits/drill/$uu\.md\$
^CALL cp gs://b-ws-$WS/qto-assets/$sha\$
^CALL cp gs://b-ws-$WS/qto-media/$uu/$sha\.mp4\$
^CALL cp gs://b-ws-$WS/backup/drill\$
^CALL cp gs://b-ws-$WS/backup/drill\$
^CALL desk $WS box-del-drill c-777 off 0\$
W
same=0; [[ $rc == 0 && "$(wc -l <"$LOG")" == "$(wc -l <"$T/want")" ]] || same=1
while IFS= read -r l <&3 && IFS= read -r re <&4; do [[ "$l" =~ $re ]] || same=1; done 3<"$LOG" 4<"$T/want"
ok "2. the live run: every call, in order, under this workspace's names" $same
grep -E '052_noncurrent.*\b1\b' "$T/out" >/dev/null; ok "2. the deletion's own inventory sees the old version" $?
live "$ACTION" DRILL_DESK=0 ROOT_KEY_JSON=
[[ $rc == 0 ]] && ! grep 'CALL desk' "$LOG" >/dev/null; ok "2. DRILL_DESK=0 needs no root key and seats no desk" $?

prd_refused() { # <action file>
  act "$1" ENV=prd TENANT_ID="$WS"; refused 'ENV=prd is refused, always' || return 1
  act "$1" ENV=prd TENANT_ID="$WS" ROOT_KEY_JSON="$KEY" DRY_RUN=0 OWNER_GO=0a1b2c3d FORCE=1; refused 'ENV=prd is refused, always'
}
prd_refused "$ACTION"; ok "3. ENV=prd is refused, dry and live, with a go and FORCE too" $?
for e in lde PRD "" "dev "; do act "$ACTION" ENV="$e" TENANT_ID="$WS" DRY_RUN=0; refused 'ENV must be dev'; ok "3. ENV='$e' is refused" $?; done
ids_refused() { # <action file>
  local w
  for w in "" t1 csitea system acme e2e e2e-del- e2e-del-0a1b2c3 e2e-del-0a1b2c3d4 e2e-del-0A1B2C3D e2e-del-0a1b2c3g "$WS " "x$WS" "$WS"$'\nt1'; do
    act "$1" ENV=dev TENANT_ID="$w" ROOT_KEY_JSON="$KEY" DRY_RUN=0; refused 'TENANT_ID must be a throwaway workspace' || { echo "not refused: '$w'"; return 1; }
  done
}
ids_refused "$ACTION"; ok "3. any workspace but e2e-del-<8 hex> is refused" $?
live "$ACTION" ROOT_KEY_JSON=; refused 'the desk needs ROOT_KEY_JSON'; ok "3. no root key" $?
live "$ACTION" DRILL_DESK=2; refused 'DRILL_DESK must be 0 or 1'; ok "3. a bad DRILL_DESK" $?
live "$ACTION" DRILL_REPO="a b"; refused 'DRILL_REPO is not'; ok "3. a bad DRILL_REPO" $?
live "$ACTION" DRY_RUN=yes; refused 'DRY_RUN must be 0 or 1'; ok "3. a bad DRY_RUN" $?

# stops <text> <call that must not follow>
stops() { ((rc == 1)) && grep -F "$1" "$T/out" >/dev/null && ! grep -E "CALL ($2)" "$LOG" >/dev/null; }
live "$ACTION" BAD_DB=rows; stops 'were not written: ERROR: boom' 'db owner|cp|desk'; ok "4. the rows fail" $?
live "$ACTION" BAD_DB=export; stops 'the public export row' 'cp|desk'; ok "4. the public export row fails" $?
zero_named() { live "$1" ZERO=auth_replica_audit; stops "no row of '$WS' in: auth_replica_audit" 'cp|desk'; }
zero_named "$ACTION"; ok "4. a table left empty is named" $?
live "$ACTION" BAD_CP=qto-media; stops 'was not written to gs://b-ws-' 'desk'; ok "4. an upload fails" $?
versions_named() { live "$1" NO_VERSIONS=1; stops "is counted in: 052_noncurrent" 'desk'; }
versions_named "$ACTION"; ok "4. a bucket that kept no old version is named" $?
live "$ACTION" BAD_DESK=1; stops 'did not come up' 'none'; ok "4. the desk fails" $?

# control <name> <check> <sed expr>: the check must fail on the changed copy
control() {
  local m="$T/$1.func.sh"; ln -sfn "$PROJ_ROOT/src/bash/run/assets" "$T/assets"; sed -E "$3" "$ACTION" >"$m"
  if cmp -s "$ACTION" "$m"; then fail "5. CONTROL $1: the sed changed nothing"; return; fi
  if "$2" "$m" >/dev/null; then fail "5. CONTROL $1: $2 still passes"; else pass "5. CONTROL $1: $2 fails (rc $rc, $(wc -l <"$LOG") calls)"; fi
}
control prd-allowed prd_refused '/ENV:-\}" != prd/d; s/ENV:-\}" == dev/ENV:-}" == @(dev|prd)/'
control any-workspace ids_refused 's/\^e2e-del-\[0-9a-f\]\{8\}\$/^[a-z0-9-]+$/'
control no-row-check zero_named '/\[\[ -z "\$bad" \]\] \|\| \{ do_log "FATAL no row/d'
control no-file-check versions_named '/\[\[ -z "\$bad" \]\] \|\| \{ do_log "FATAL nothing of/d'

echo "---"; ((fails == 0)) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
