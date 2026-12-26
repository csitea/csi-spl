#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_tenant_host_reserve (spec 158 H4), hermetic: the DB rows,
# the env cnf and gh are stubs; the overlay is a SYNTHETIC file (zq-* slugs
# are made up, no real hidden name is here). The stub gh logs each call and
# keeps the secret's content and time.
#   1. on another box it refuses before any read, naming the pull command
#   2. the token: with RESERVE_GH_TOKEN_FILE unset the box credential
#      (GH_BOX_TOKEN_FILE, a synthetic KEY=value file) is read, and gh's
#      environment holds only its ALL_CSI_GITHUB_TOKEN value; with no
#      credential, a file open to its group or others (640, 644) or a file
#      with no token line DRY_RUN=0 fails fast, nothing read or written
#   3. a new hidden pending row: the stamped overlay line, then the box sync,
#      then the secret set from the overlay (stdin, content equal), then the
#      read back, then the row's detail, in that order; the token never in
#      argv; no log line names the slug
#   4. CONTROLS: a visible (TENANT_VISIBLE / cnf-listed), an e2e*, an unpaid,
#      a suspended and an already-placed row -> no line, no secret, no detail
#   5. a second run changes nothing; a run after a refused secret set
#      publishes again (no lost line)
#   6. past HOST_RESERVE_HOLD: workflow 40 is dispatched once for the env;
#      inside the hold it is not; a refused dispatch only warns
#   7. the dry run reads, counts and writes nothing
#   8. a failing psql / proxy that prints the slug: the read and the detail
#      write log a fixed line and the rc, never the slug
#   9. SPL-8318: a slug any cnf file names under a tenant key (all.env.yaml's
#      docs.repo_export_tenants, a map key, a comma list) is never reserved,
#      a longer name that only contains it is; an unreadable cnf file
#      reserves nothing in that env. SPL-8460: each skip is one INFO line
#      (N2); the value of a key that names no workspace is no public name
#      (N2); an absent or empty all.env.yaml reserves nothing, run red (N1)
#  10. SPL-8318: a slug that is a word in the tracked tree is refused with one
#      line and no name; the other rows of the pass are still reserved
#  11. SPL-9691, a counting test with stub gcloud / psql and a fake clock:
#      idle ticks within the held login's life start gcloud once per env;
#      past the life once more; a new row is reserved and marked in the SAME
#      tick on the held login; a rotated password or a revoked token drops
#      it, reads it once and retries in the tick; the held file is 600 and
#      no output carries the password or the token
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

bash -n "$PROJ_ROOT/src/bash/run/spl-tenant-host-reserve.func.sh" || { echo "FAIL: bash -n"; exit 1; }

FAKE="$T/app"
for e in dev prd; do
  mkdir -p "$FAKE/csi-spl-cnf/csi-spl"
  printf 'env:\n  dns:\n    mapped_tenants: [t1, zq-pub]\n  steps:\n    019-firebase-static-site:\n      wui_default_tenant: "apex0"\n    052-gcs-workspace-docs:\n      workspaces: [t1, zq-pub]\n' >"$FAKE/csi-spl-cnf/csi-spl/$e.env.yaml"
done
# the shared cnf names slugs outside the two lists of the env file (SPL-8318)
ALL="$FAKE/csi-spl-cnf/csi-spl/all.env.yaml"
# under TENANT KEYS only (SPL-8460 N2): a list, a map's keys, a comma list;
# zq-np is the value of a key that names no workspace, so it is no public name
printf 'env:\n  docs:\n    repo_export_tenants: [zq-sys, t1]\n    seat_workspaces:\n      zq-key: example-org/example-docs\n  hub:\n    pilot_tenants: "t1, zq-csv"\n    commit_issue_prefix: zq-np\n    max_workspaces: 50\n' >"$ALL"
cp "$ALL" "$T/all.keep"
# the tree the word guard reads: a synthetic checkout, never this repo (this
# file names every zq-* slug)
export SPL_PRIVATE_TREE="$T/tree"
mkdir -p "$SPL_PRIVATE_TREE"; git init -q "$SPL_PRIVATE_TREE"
printf 'The zq-plain word is in this readme.\n' >"$SPL_PRIVATE_TREE/README.md"
git -C "$SPL_PRIVATE_TREE" add README.md
mkdir -p "$T/bin" "$T/state"
# stub gh: logs argv (one line), keeps the secret from stdin and its time
cat >"$T/bin/gh" <<'S'
#!/usr/bin/env bash
tk=${GH_TOKEN:+other}; [[ "${GH_TOKEN:-}" == "$WANT_TOKEN" ]] && tk=exact
echo "gh $* token=$tk" >>"$GH_LOG"
case "$1 $2" in
  "secret set") [[ -e "$T_DIR/gh.secret.deny" ]] && exit 1; cat >"$T_DIR/secret.yaml"; date -u +%Y-%m-%dT%H:%M:%SZ >"$T_DIR/secret.at"; echo "SECRET" >>"$ORDER_LOG" ;;
  "api repos/"*) echo "READBACK" >>"$ORDER_LOG"; cat "$T_DIR/secret.at" 2>/dev/null || echo 2001-01-01T00:00:00Z ;;
  "workflow run") [[ -e "$T_DIR/gh.dispatch.deny" ]] && exit 1; echo "DISPATCH $*" >>"$ORDER_LOG" ;;
esac
S
chmod +x "$T/bin/gh"
printf 'OTHER_CSI_KEY=not-the-token\nexport ALL_CSI_GITHUB_TOKEN="ghp_synthetic_test_token"\n' >"$T/token"; chmod 600 "$T/token"
OVL="$T/home/.gcp/.csi/csi-spl-private.yaml"; mkdir -p "${OVL%/*}"
export GH_LOG="$T/gh.log" ORDER_LOG="$T/order.log" T_DIR="$T" WANT_TOKEN=ghp_synthetic_test_token

# stub gcloud: logs `<group> <cmd>` (never a value); the DSN secret carries
# the password in $T/pw, a token mint answers tok-<n> and adds it to the ones
# the stub proxy accepts ($T/tok.valid; emptied = every token revoked)
cat >"$T/bin/gcloud" <<'S'
#!/usr/bin/env bash
echo "gcloud $1 $2" >>"$T_DIR/gcloud.log"
case "$1 $2" in
  "secrets versions") printf 'postgres://hub:%s@/spool?host=/cloudsql/p:r:i\n' "$(cat "$T_DIR/pw")" ;;
  "auth print-access-token") n=$(( $(cat "$T_DIR/tok.n" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$T_DIR/tok.n"; echo "tok-$n" | tee -a "$T_DIR/tok.valid" ;;
esac
S
# stub psql: refuses a password that is not $T/pw (and says so with a slug, as
# a real error may); reads print STUB_ROWS_<env>, writes log MARK
cat >"$T/bin/psql" <<'S'
#!/usr/bin/env bash
in=$(cat); echo "psql $ENV" >>"$T_DIR/psql.log"
[[ "${PGPASSWORD:-}" == "$(cat "$T_DIR/pw")" ]] || { echo "psql: FATAL: password authentication failed (zq-leak)" >&2; exit 2; }
if [[ "$in" == *"FROM tenant_hosts h"* ]]; then v="STUB_ROWS_$ENV"; printf '%s\n' "${!v:-}"; else echo "MARK $ENV" >>"$ORDER_LOG"; echo "prev pending 1"; fi
S
chmod +x "$T/bin/gcloud" "$T/bin/psql"; echo pw-one >"$T/pw"

# run SNIPPET with every orc function loaded and the cloud / DB edges stubbed;
# STUB_ROWS_<env>: `row <tenant> <status> <billing> <on|off> <age s>` lines
in_orc() {
  env PATH="$T/bin:$PATH" PROJ_PATH="$FAKE/csi-spl-orc" APP_PATH="$FAKE" SPOOL_DESK_BOX=sat \
    HOME="$T/home" SPOOL_CLOUD_PROVIDER=gcp SPL_PRIVATE_CNF= RESERVE_STATE_DIR="$T/state" RESERVE_GH_REPO=example-org/example-repo TENANT_VISIBLE=0 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in '"$PROJ_ROOT"'/lib/bash/funcs/*.func.sh '"$PROJ_ROOT"'/src/bash/run/*.func.sh; do source "$f"; done
    do_spl_cloud_cnf() { SPL_ORG_APP=csi-spl SPL_CNF=/dev/null SPL_PROJECT="csi-spl-$ENV" SPL_DSN_SECRET=dsn-secret; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa@example.iam.gserviceaccount.com; }
    do_require_bin() { :; }
    do_spl_private_overlay_sync() { echo SYNC >>"$ORDER_LOG"; }
    spl_via_proxy() {
      local v="STUB_ROWS_$ENV"
      case "$1" in
        _spl_th_open_rows) [[ -e "$T_DIR/rows.leak.$ENV" ]] && { echo "ERROR: relation tenant_hosts: row zq-leak violates check"; echo "psql: zq-leak" >&2; return 3; }
          [[ -e "$T_DIR/rows.deny.$ENV" ]] && return 1; printf "INFO Cloud SQL proxy up\n%s\n" "${!v:-}" ;;
        _spl_th_mark_sql) [[ -e "$T_DIR/mark.leak" ]] && { echo "ERROR: update tenant_hosts where tenant=$2 failed"; echo "psql: $2" >&2; return 4; }
          echo "MARK $ENV $2 $3 :: $4" >>"$ORDER_LOG"; echo "prev pending 1" ;;
      esac
    }
    eval "$SNIPPET"'
}
reset() { rm -rf "$T/state"; mkdir -p "$T/state"; : >"$GH_LOG"; : >"$ORDER_LOG"; rm -f "$T"/secret.* "$T"/gh.*.deny "$T"/rows.deny.* "$T"/rows.leak.* "$T"/mark.leak; printf 'workspaces:\n  ws-hidden-01: zq-old\n' >"$OVL"; chmod 600 "$OVL"; }
run() { SNIPPET='do_spl_tenant_host_reserve' in_orc "$@" 2>&1; }

# --- 1. another box -----------------------------------------------------------
reset
out=$(run SPOOL_DESK_BOX=boxb DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -ne 0 ]] && grep -q 'does not hold the master private overlay (box sat)' <<<"$out" && grep -q 'do_spl_private_overlay_pull' <<<"$out" &&
  [[ ! -s "$GH_LOG" && ! -s "$ORDER_LOG" ]] && ! grep -q zq-new "$OVL" &&
  pass "1. refused on another box before any read, naming the pull" || fail "1. other box rc=$rc gh=[$(cat "$GH_LOG")] :: $out"

# --- 2. the token -------------------------------------------------------------
reset
out=$(run DRY_RUN=0 STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -ne 0 ]] && grep -q "the box GitHub credential $T/home/.github/.csi/crs is missing" <<<"$out" && [[ ! -s "$ORDER_LOG" && ! -s "$GH_LOG" ]] && ! grep -q zq-new "$OVL" &&
  pass "2. DRY_RUN=0 with no override and no box credential fails fast: nothing read, nothing added" || fail "2. no token rc=$rc :: $out"
reset; mkdir -p "$T/crs"; cp "$T/token" "$T/crs/crs"; chmod 600 "$T/crs/crs"
out=$(run DRY_RUN=0 GH_BOX_TOKEN_FILE="$T/crs/crs" STUB_ROWS_dev='row zq-new pending active on 60' STUB_ROWS_prd=''); rc=$?
[[ $rc -eq 0 ]] && grep -q 'ws-hidden-02: zq-new' "$OVL" && grep -q 'secret set SPL_PRIVATE_CNF_YAML .* token=exact$' "$GH_LOG" &&
  ! grep -q 'token=other' "$GH_LOG" && ! grep -q ghp_synthetic <<<"$out$(cat "$GH_LOG")" &&
  pass "2. RESERVE_GH_TOKEN_FILE unset: the box credential is read, gh gets only its token value" || fail "2. box credential rc=$rc gh=[$(cat "$GH_LOG")] :: $out"
reset; chmod 644 "$T/crs/crs"
out=$(run DRY_RUN=0 GH_BOX_TOKEN_FILE="$T/crs/crs" STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -ne 0 ]] && grep -q 'the box GitHub credential .* is open to its group or other users (mode 644, 600 or 400 only)' <<<"$out" && [[ ! -s "$GH_LOG" ]] && ! grep -q zq-new "$OVL" &&
  pass "2. CONTROL: a box credential readable by others is refused" || fail "2. open box credential rc=$rc :: $out"
reset; printf 'OTHER_CSI_KEY=not-the-token\n' >"$T/crs/crs"; chmod 600 "$T/crs/crs"
out=$(run DRY_RUN=0 GH_BOX_TOKEN_FILE="$T/crs/crs" STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -ne 0 ]] && grep -q 'holds no token. Nothing reserved' <<<"$out" && [[ ! -s "$GH_LOG" && ! -s "$ORDER_LOG" ]] && ! grep -q zq-new "$OVL" &&
  pass "2. CONTROL: a credential with no ALL_CSI_GITHUB_TOKEN line is refused before any read" || fail "2. no token line rc=$rc :: $out"
reset
cp "$T/token" "$T/token-open"; chmod 644 "$T/token-open"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token-open" STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -ne 0 ]] && grep -q 'open to its group or other users (mode 644, 600 or 400 only)' <<<"$out" && ! grep -q zq-new "$OVL" &&
  pass "2. CONTROL: a token file readable by others is refused" || fail "2. open token rc=$rc :: $out"
cp "$T/token" "$T/token-group"; chmod 640 "$T/token-group"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token-group" STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -ne 0 ]] && grep -q 'open to its group or other users (mode 640, 600 or 400 only)' <<<"$out" && ! grep -q zq-new "$OVL" && [[ ! -s "$GH_LOG" ]] &&
  pass "2. CONTROL: a token file readable by its group (640) is refused" || fail "2. group token rc=$rc :: $out"
cp "$T/token" "$T/token-ro"; chmod 400 "$T/token-ro"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token-ro" STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -eq 0 ]] && grep -q 'ws-hidden-02: zq-new' "$OVL" && pass "2. a 400 token file is accepted" || fail "2. 400 token rc=$rc :: $out"

# --- 3. a new hidden row: order, content, no slug in a log -------------------
reset
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 60' STUB_ROWS_prd=''); rc=$?
line=$(grep -E '^  ws-hidden-02: zq-new  # reserved [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$' "$OVL")
[[ $rc -eq 0 && -n "$line" ]] && pass "3. the overlay gets the next placeholder, stamped '# reserved <ts>'" || fail "3. overlay rc=$rc: $(cat "$OVL") :: $out"
ord=$(cut -d' ' -f1 "$ORDER_LOG" | paste -sd' ')
[[ "$ord" == "SYNC SECRET READBACK MARK" ]] && pass "3. order: box sync, secret set, read back, detail ($ord)" || fail "3. order [$ord]: $(cat "$ORDER_LOG")"
cmp -s "$OVL" "$T/secret.yaml" && pass "3. the secret holds the overlay as it is now (from stdin)" || fail "3. secret content differs"
grep -q 'MARK dev zq-new pending :: placeholder reserved .* (ws-hidden-02)' "$ORDER_LOG" &&
  pass "3. the row's detail: placeholder reserved <ts> (ws-hidden-02)" || fail "3. detail: $(cat "$ORDER_LOG")"
grep -q 'secret set SPL_PRIVATE_CNF_YAML -R example-org/example-repo token=exact' "$GH_LOG" && ! grep -q ghp_synthetic "$GH_LOG" &&
  pass "3. gh gets the override file's parsed token in its environment, never in argv" || fail "3. gh argv: $(cat "$GH_LOG")"
grep -n zq-new <<<"$out" && fail "3. a log line names the hidden slug (above)" || pass "3. no log line names the slug ($(grep -c . <<<"$out") lines)"
grep -q 'ws-hidden-02 reserved' <<<"$out" && pass "3. the log names the placeholder" || fail "3. log: $out"
! grep -q 'workflow run' "$GH_LOG" && pass "3. inside the hold: no dispatch yet" || fail "3. dispatched inside the hold: $(cat "$GH_LOG")"

# --- 4. CONTROLS: rows the reconcile never adds as a new hidden one ----------
reset
rows=$'row zq-pub pending active on 60\nrow e2e-zq pending active on 60\nrow zq-unpaid pending unpaid on 60\nrow zq-off pending active off 60\nrow zq-old pending active on 60\nrow zq-gone removing active on 60\nrow apex0 pending active on 60'
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev="$rows"); rc=$?
[[ $rc -eq 0 && "$(grep -c ws-hidden "$OVL")" == 1 && ! -s "$GH_LOG" ]] && ! grep -q MARK "$ORDER_LOG" &&
  pass "4. CONTROL: a cnf-listed, an e2e*, an unpaid, a suspended, an already-placed, a removing and the apex row -> no line, no secret, no detail" ||
  fail "4. controls rc=$rc ovl=[$(cat "$OVL")] gh=[$(cat "$GH_LOG")] :: $out"
reset
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" TENANT_VISIBLE=1 STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -eq 0 && "$(grep -c ws-hidden "$OVL")" == 1 && ! -s "$GH_LOG" ]] && pass "4. CONTROL: TENANT_VISIBLE=1 -> nothing reserved" || fail "4. visible rc=$rc :: $out"

# --- 5. idempotent; a refused secret is published again ----------------------
reset
run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 60' >/dev/null
: >"$GH_LOG"; : >"$ORDER_LOG"; cp "$OVL" "$T/ovl.after1"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 120'); rc=$?
[[ $rc -eq 0 ]] && cmp -s "$OVL" "$T/ovl.after1" && [[ ! -s "$GH_LOG" ]] &&
  pass "5. a second run: the same overlay, no secret call" || fail "5. second run rc=$rc gh=[$(cat "$GH_LOG")] :: $out"
reset; touch "$T/gh.secret.deny"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -ne 0 ]] && grep -q 'gh secret set SPL_PRIVATE_CNF_YAML .* failed' <<<"$out" && ! grep -q MARK "$ORDER_LOG" &&
  pass "5. a refused secret set fails the run, writes no detail" || fail "5. deny rc=$rc :: $out"
rm -f "$T/gh.secret.deny"; : >"$ORDER_LOG"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 120'); rc=$?
[[ $rc -eq 0 ]] && cmp -s "$OVL" "$T/secret.yaml" && grep -q MARK "$ORDER_LOG" && [[ "$(grep -c zq-new "$OVL")" == 1 ]] &&
  pass "5. the next run publishes the line it already holds, then writes the detail" || fail "5. retry rc=$rc ord=[$(cat "$ORDER_LOG")] :: $out"
# CONTROL: the read back must be this run's
reset
out=$(SNIPPET='spl_thr_gh() { [[ "$2 $3" == "secret set" ]] && { cat >/dev/null; return 0; }; [[ "$2" == api ]] && { echo 2001-01-01T00:00:00Z; return 0; }; }; do_spl_tenant_host_reserve' \
  in_orc DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 60' 2>&1); rc=$?
[[ $rc -ne 0 ]] && grep -q "is not this run's" <<<"$out" && ! grep -q MARK "$ORDER_LOG" && [[ -e "$T/state/unpublished" ]] &&
  pass "5. CONTROL: an old updated_at on read back -> not confirmed, no detail, published again next run" || fail "5. stale rc=$rc :: $out"

# --- 6. the dispatch after the hold -------------------------------------------
reset
printf 'workspaces:\n  ws-hidden-01: zq-old\n  ws-hidden-02: zq-new  # reserved %s\n' "$(date -u -d '-6 min' +%Y-%m-%dT%H:%M:%SZ)" >"$OVL"
rm -f "$T/state/unpublished"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 400' STUB_ROWS_prd=''); rc=$?
[[ $rc -eq 0 && "$(grep -c 'workflow run 40_tenant-host-reconcile.yml -R example-org/example-repo -f environment=dev' "$GH_LOG")" == 1 ]] &&
  grep -qx 'dev ws-hidden-02' "$T/state/dispatched" && ! grep -q 'environment=prd' "$GH_LOG" &&
  pass "6. past the 5 min hold: workflow 40 dispatched once, for dev only" || fail "6. dispatch rc=$rc gh=[$(cat "$GH_LOG")] :: $out"
: >"$GH_LOG"
run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new failed active on 500' >/dev/null
[[ ! -s "$GH_LOG" ]] && pass "6. a second run does not dispatch again" || fail "6. re-dispatch: $(cat "$GH_LOG")"
reset
printf 'workspaces:\n  ws-hidden-01: zq-old\n  ws-hidden-02: zq-new  # reserved %s\n' "$(date -u -d '-3 min' +%Y-%m-%dT%H:%M:%SZ)" >"$OVL"
rm -f "$T/state/unpublished"
run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 200' >/dev/null
! grep -q 'workflow run' "$GH_LOG" && pass "6. CONTROL: 3 min into the hold, no dispatch" || fail "6. dispatched in hold: $(cat "$GH_LOG")"
reset
printf 'workspaces:\n  ws-hidden-01: zq-old\n  ws-hidden-02: zq-new  # reserved %s\n' "$(date -u -d '-6 min' +%Y-%m-%dT%H:%M:%SZ)" >"$OVL"
rm -f "$T/state/unpublished"; touch "$T/gh.dispatch.deny"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 400'); rc=$?
[[ $rc -eq 0 ]] && grep -q 'dispatch refused .* 15-minute schedule adds ws-hidden-02' <<<"$out" && [[ ! -s "$T/state/dispatched" ]] &&
  pass "6. a refused dispatch only warns; it is tried again next run" || fail "6. dispatch deny rc=$rc :: $out"

# --- 7. the dry run -------------------------------------------------------------
reset
out=$(run STUB_ROWS_dev='row zq-new pending active on 60' STUB_ROWS_prd='row zq-two pending active on 60'); rc=$?
[[ $rc -eq 0 && "$(grep -c ws-hidden "$OVL")" == 1 && ! -s "$GH_LOG" && ! -s "$ORDER_LOG" ]] &&
  grep -q 'DRY_RUN dev: would reserve a placeholder for 1 new hidden' <<<"$out" && grep -q 'DRY_RUN prd: would reserve' <<<"$out" &&
  ! grep -qE 'zq-new|zq-two' <<<"$out" &&
  pass "7. DRY_RUN: counts per env, writes nothing, calls no gh, names no slug" || fail "7. dry rc=$rc :: $out"
# one env unreadable: the other still reserves, the run is red
reset; touch "$T/rows.deny.dev"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_prd='row zq-two pending active on 60'); rc=$?
[[ $rc -ne 0 ]] && grep -q 'ws-hidden-02: zq-two' "$OVL" && grep -q 'WARN dev: open rows not read' <<<"$out" &&
  pass "7. dev unreadable: prd still reserves, the run is red" || fail "7. one env rc=$rc :: $out"

# --- 8. psql / proxy errors never reach the log with a slug --------------------
reset; touch "$T/rows.leak.dev"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_prd=''); rc=$?
[[ $rc -ne 0 ]] && grep -q 'WARN dev: the open rows read failed (rc 3; its output withheld' <<<"$out" && ! grep -q zq-leak <<<"$out" &&
  pass "8. a failing rows read that prints a slug: fixed line + rc, no slug in the log" || fail "8. read leak rc=$rc :: $out"
reset; touch "$T/mark.leak"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 60' STUB_ROWS_prd=''); rc=$?
grep -q 'WARN dev: tenant_hosts ws-hidden-02 detail not written (rc 4; its output withheld)' <<<"$out" && ! grep -q zq-new <<<"$out" &&
  pass "8. a failing detail write that prints the slug: placeholder + rc only, no slug in the log" || fail "8. mark leak rc=$rc :: $out"

# --- 9. a slug the cnf names anywhere is public: never reserved (SPL-8318) ------
for t in zq-sys zq-key zq-csv; do
  reset
  out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev="row $t pending active on 60" STUB_ROWS_prd="row $t pending active on 60"); rc=$?
  [[ $rc -eq 0 && "$(grep -c ws-hidden "$OVL")" == 1 && ! -s "$GH_LOG" && ! -s "$ORDER_LOG" ]] &&
    pass "9. $t, named only in all.env.yaml, is not reserved" || fail "9. $t rc=$rc ovl=[$(cat "$OVL")] :: $out"
  [[ "$(grep -c "INFO dev: 1 open row(s) named in the cnf, public, not reserved: $t (workflow 40 reports each as pending provision" <<<"$out")" == 1 ]] &&
    pass "9. SPL-8460 N2: the skip of $t is said in one INFO line" || fail "9. no skip line for $t :: $out"
done
reset
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-np pending active on 60' STUB_ROWS_prd=''); rc=$?
[[ $rc -eq 0 ]] && grep -q 'ws-hidden-02: zq-np' "$OVL" && ! grep -q 'named in the cnf' <<<"$out" &&
  pass "9. SPL-8460 N2: a slug that is only the value of a non-tenant key (commit_issue_prefix) is reserved" || fail "9. zq-np rc=$rc ovl=[$(cat "$OVL")] :: $out"
# SPL-8460 N1: no all.env.yaml, or an empty one, is no partial list: nothing reserved, the run red
for how in absent empty; do
  reset
  if [[ $how == absent ]]; then mv "$ALL" "$T/all.moved"; else : >"$ALL"; fi
  out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 60' STUB_ROWS_prd='row zq-new pending active on 60'); rc=$?
  [[ $rc -ne 0 && "$(grep -c ws-hidden "$OVL")" == 1 && ! -s "$GH_LOG" ]] && grep -q 'FATAL .*all.env.yaml is' <<<"$out" &&
    grep -q 'WARN dev: the cnf files do not read' <<<"$out" && grep -q 'WARN prd: the cnf files do not read' <<<"$out" &&
    pass "9. SPL-8460 N1: all.env.yaml $how: a FATAL line, nothing reserved in either env, the run is red" || fail "9. all.env.yaml $how rc=$rc ovl=[$(cat "$OVL")] :: $out"
  rm -f "$T/all.moved"; cp "$T/all.keep" "$ALL"
done
reset
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-sys2 pending active on 60'); rc=$?
[[ $rc -eq 0 ]] && grep -q 'ws-hidden-02: zq-sys2' "$OVL" &&
  pass "9. CONTROL: a longer name that only starts with a cnf slug is reserved" || fail "9. zq-sys2 rc=$rc :: $out"
reset; printf 'env: [unclosed\n' >"$ALL"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -ne 0 && "$(grep -c ws-hidden "$OVL")" == 1 && ! -s "$GH_LOG" ]] && grep -q 'WARN dev: the cnf files do not read' <<<"$out" &&
  pass "9. a cnf file that does not parse: nothing reserved, the run is red" || fail "9. bad cnf rc=$rc :: $out"
cp "$T/all.keep" "$ALL"

# --- 10. a plain word of the tree is refused, the others go on (SPL-8318) --------
reset
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev=$'row zq-plain pending active on 60\nrow zq-new pending active on 60'); rc=$?
[[ $rc -eq 0 ]] && ! grep -q zq-plain "$OVL" && grep -q 'ws-hidden-02: zq-new' "$OVL" &&
  [[ "$(grep -c 'WARN dev: 1 new workspace(s) not reserved: the name is a word in 1 tracked file' <<<"$out")" == 1 ]] && ! grep -q zq-plain <<<"$out" &&
  pass "10. a word of the tree is refused in one line with no name, the other row is reserved" || fail "10. word rc=$rc ovl=[$(cat "$OVL")] :: $out"
reset
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-plain pending active on 60'); rc=$?
[[ $rc -eq 0 && ! -s "$GH_LOG" && ! -e "$T/state/unpublished" ]] &&
  pass "10. only a refused row: nothing to publish, the secret is not set" || fail "10. publish rc=$rc gh=[$(cat "$GH_LOG")] :: $out"
reset; printf 'forms_only:\n  - zq-plain\n' >>"$OVL"
out=$(run DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-plain pending active on 60'); rc=$?
[[ $rc -eq 0 ]] && grep -q 'ws-hidden-02: zq-plain' "$OVL" &&
  pass "10. CONTROL: a person listed it under forms_only: it is reserved" || fail "10. forms_only rc=$rc :: $out"
reset
out=$(run DRY_RUN=0 SPL_PRIVATE_TREE="$T/no-tree" RESERVE_GH_TOKEN_FILE="$T/token" STUB_ROWS_dev='row zq-new pending active on 60'); rc=$?
[[ $rc -ne 0 && "$(grep -c ws-hidden "$OVL")" == 1 && ! -s "$GH_LOG" ]] && grep -q 'FATAL .*cannot be searched' <<<"$out" &&
  pass "10. a tree that cannot be searched: nothing reserved, the run is red" || fail "10. no tree rc=$rc :: $out"

# --- 11. the held DB login: no gcloud in an idle tick (SPL-9691) ------------------
# the real spl_via_proxy, _spl_th_open_rows and _spl_th_mark_sql over stub
# gcloud and psql; the proxy start mints its token through gcloud and accepts
# only the valid one; the clock is $T/clock, moved by hand
REAL_PROXY='source "'"$PROJ_ROOT"'/lib/bash/funcs/spl-cloud-cnf.func.sh"
  do_spl_cloud_cnf() { SPL_ORG_APP=csi-spl SPL_CNF=/dev/null SPL_PROJECT="csi-spl-$ENV" SPL_DSN_SECRET=dsn-secret SPL_STATE_DIR="$T_DIR"; }
  do_gcp_pin_account() { gcloud auth activate-service-account >/dev/null; GCP_ACCOUNT="sa-$ENV@example.iam.gserviceaccount.com"; }
  spl_sql_proxy_start() { local tk; tk="$(gcloud auth print-access-token --account="$GCP_ACCOUNT")"; grep -qxF -- "$tk" "$T_DIR/tok.valid" || return 1; SPL_PROXY_PORT=5999; }
  spl_sql_proxy_stop() { :; }
  spl_thr_now() { cat "$T_DIR/clock"; }'
tick() { SNIPPET="$REAL_PROXY"'
  do_spl_tenant_host_reserve' in_orc DRY_RUN=0 RESERVE_GH_TOKEN_FILE="$T/token" RESERVE_CACHE_TTL=1800 STUB_ROWS_dev='row zq-old pending active on 60' STUB_ROWS_prd='' "$@" 2>&1; }
gc() { grep -c "^gcloud $1" "$T/gcloud.log" 2>/dev/null || :; }
reset; : >"$T/gcloud.log"; : >"$T/psql.log"; rm -f "$T"/tok.*; echo pw-one >"$T/pw"; echo 100000 >"$T/clock"
all=""; bad=0
for _ in $(seq 1 10); do
  out=$(tick); rc=$?; all+="$out"; (( rc == 0 )) || bad=$((bad + 1))
  echo $(( $(cat "$T/clock") + 60 )) >"$T/clock"
done
[[ $bad == 0 && "$(gc 'secrets')" == 2 && "$(gc 'auth print')" == 2 && "$(gc 'auth activate')" == 2 && "$(grep -c . "$T/psql.log")" == 20 ]] &&
  pass "11. 10 idle ticks in 540 s: gcloud reads the secret and mints a token once per env (2 + 2), psql reads 20 times" ||
  fail "11. idle ticks bad=$bad secrets=$(gc secrets) tokens=$(gc 'auth print') activate=$(gc 'auth activate') psql=$(grep -c . "$T/psql.log") :: $out"
[[ "$(stat -c %a "$T/state/login.dev")" == 600 && "$(stat -c %a "$T/state/login.prd")" == 600 ]] && ! grep -qE 'pw-one|tok-[0-9]' <<<"$all" &&
  pass "11. the held login files are mode 600; no output carries the password or the token" || fail "11. mode $(stat -c %a "$T/state/login.dev") or a value in the output"
echo $(( $(cat "$T/clock") + 1800 )) >"$T/clock"
out=$(tick); rc=$?
[[ $rc == 0 && "$(gc secrets)" == 4 && "$(gc 'auth print')" == 4 ]] && pass "11. past the held life: one more read per env" || fail "11. expiry rc=$rc secrets=$(gc secrets) :: $out"
out=$(tick STUB_ROWS_dev='row zq-old pending active on 60
row zq-fresh pending active on 30'); rc=$?
[[ $rc == 0 && "$(gc secrets)" == 4 && "$(gc 'auth print')" == 4 ]] && grep -qE '^  ws-hidden-02: zq-fresh  # reserved ' "$OVL" && grep -q '^SECRET' "$ORDER_LOG" && grep -q '^MARK dev' "$ORDER_LOG" &&
  pass "11. a new row on the held login: reserved, published and marked in the same tick, no gcloud" || fail "11. new row rc=$rc secrets=$(gc secrets) order=[$(paste -sd' ' "$ORDER_LOG")] :: $out"
: >"$ORDER_LOG"; echo pw-two >"$T/pw"
out=$(tick); rc=$?
[[ $rc == 0 && "$(gc secrets)" == 6 && "$(grep -c 'held DB login failed' <<<"$out")" == 2 ]] && ! grep -qE 'zq-leak|pw-|tok-[0-9]' <<<"$out" && ! grep -q 'WARN' <<<"$out" &&
  pass "11. a rotated password: each env drops its held login, reads it once and retries in the tick (no slug, no value logged)" || fail "11. auth fail rc=$rc secrets=$(gc secrets) :: $out"
out=$(tick); rc=$?
[[ $rc == 0 && "$(gc secrets)" == 6 ]] && pass "11. the tick after the refresh starts no gcloud" || fail "11. after refresh secrets=$(gc secrets) :: $out"
: >"$T/tok.valid"
out=$(tick RESERVE_ENVS=dev); rc=$?
[[ $rc == 0 && "$(gc secrets)" == 7 && "$(gc 'auth print')" == 7 ]] && grep -q 'dev: the held DB login failed' <<<"$out" &&
  pass "11. a revoked token: read once more and retried" || fail "11. revoked rc=$rc secrets=$(gc secrets) tokens=$(gc 'auth print') :: $out"
chmod 644 "$T/state/login.dev"
out=$(tick RESERVE_ENVS=dev); rc=$?
[[ $rc == 0 && "$(gc secrets)" == 8 && "$(stat -c %a "$T/state/login.dev")" == 600 ]] &&
  pass "11. CONTROL: a held file open to others is not used, it is read again and written 600" || fail "11. open file rc=$rc secrets=$(gc secrets) :: $out"
out=$(tick RESERVE_ENVS=dev RESERVE_CACHE_TTL=0); rc=$?
[[ $rc == 0 && "$(gc secrets)" == 9 ]] && pass "11. CONTROL: RESERVE_CACHE_TTL=0 uses no held login, it reads one" || fail "11. ttl 0 secrets=$(gc secrets) :: $out"

[[ $fails == 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
