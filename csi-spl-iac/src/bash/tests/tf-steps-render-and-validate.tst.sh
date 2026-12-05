#!/usr/bin/env bash
# pre-push-tier: slow -- terraform validate of every step, minutes (CI workflow 10 iac-suite runs it)
# test-timeout: 480 -- <=66..109 s on green CI, 284..322 s solo at load 57..107 on 16 cores (c-411, n=3); the 120 s default killed it
#------------------------------------------------------------------------------
# Purpose: the committed tfvars are what tpl-gen renders from the committed
#          yaml TODAY (an edited yaml that was never re-rendered fails here),
#          the bucket steps keep their access model, and every step is terraform-fmt clean and validates.
#          A missing tpl-gen clone or terraform binary is a FAIL (spec 007
#          T070): the suite used to SKIP both from any worktree or any user
#          but the owner and still print "PASS: all", having validated
#          nothing. SPL_TF_ALLOW_SKIP=1 turns the two back into SKIPs, and the
#          summary then says PARTIAL, never "all".
#          Control: a copy of 016 with a planted undeclared reference MUST
#          fail validate; a validate that accepts it proves nothing.
#
#          tpl-gen: $TPL_GEN_DIR, else <app>/tpl-gen, else the tpl-gen clone
#          beside the MAIN checkout (a worktree has none of its own: it is
#          git-ignored). terraform: $TF_BIN, else the newest
#          $HOME/.local/share/csi-spl/bin/terraform-*, else terraform on PATH.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
skipped=0
skip() {
  if [[ "${SPL_TF_ALLOW_SKIP:-0}" == 1 ]]; then echo "SKIP: $1"; skipped=$((skipped + 1));
  else fail "$1 (a skip validates nothing; install it, or SPL_TF_ALLOW_SKIP=1 to accept a PARTIAL run)"; fi
}

# --- 1. renders are in sync with the yaml -------------------------------------
TPG=""
main_root=$(git -C "$APP_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null | xargs -r dirname)
for c in "${TPL_GEN_DIR:-}" "$APP_ROOT/tpl-gen" "${main_root:+$main_root/tpl-gen}"; do
  [[ -n "$c" && -x "$c/src/python/tpl-gen/.venv/bin/python" ]] && { TPG="$c/src/python/tpl-gen"; break; }
done
if [[ -n "$TPG" ]]; then
  for env in dev prd; do
    # tpl-gen maps a template to its output by stripping as many leading path
    # components as TGT has, so TGT must sit exactly as deep as PROJ_ROOT.
    tmp=$(mktemp -d) tgt=""
    tgt="$tmp"
    while (( $(tr -cd / <<<"$tgt" | wc -c) < $(tr -cd / <<<"$PROJ_ROOT" | wc -c) )); do tgt="$tgt/d"; done
    mkdir -p "$tgt/csi-spl"
    # shellcheck disable=SC1091
    source "$PROJ_ROOT/lib/bash/funcs/spl-merged-cnf.func.sh"
    do_spl_merged_cnf "$APP_ROOT/csi-spl-cnf/csi-spl" "$env" "$tgt/csi-spl/$env.env.yaml"
    ( cd "$TPG" && ORG=csi APP=spl ENV="$env" CNF_SRC="$tgt/csi-spl/$env.env.yaml" \
        TPL_SRC="$PROJ_ROOT/src/tpl/%org%-%app%/%env%/tf" TGT="$tgt" \
        .venv/bin/python tpl_gen/tpl_gen.py >/dev/null 2>&1 )
    n_new=$(find "$tgt/csi-spl/$env/tf" -name '*.tfvars' 2>/dev/null | wc -l)
    if (( n_new > 0 )) && diff -r "$tgt/csi-spl/$env/tf" "$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf" >/dev/null; then
      pass "$env tfvars are in sync with $env.env.yaml ($n_new files rendered)"
    else
      fail "$env tfvars differ from a fresh render (run ENV=$env ./run -a do_tpl_gen)"
    fi
    rm -rf "$tmp"
  done
else
  skip "no tpl-gen venv (TPL_GEN_DIR, $APP_ROOT/tpl-gen, ${main_root:-<main checkout>}/tpl-gen)"
fi

# --- 2b. the hub steps (030/040/050) ------------------------------------------
TFD="$PROJ_ROOT/src/terraform"
f="$TFD/050-gcs-files/03-files-bucket.tf"
grep -qE '^\s*uniform_bucket_level_access\s*=\s*true' "$f" && pass "files bucket: uniform bucket-level access on" || fail "files bucket: uniform access is not true"
grep -qE '^\s*public_access_prevention\s*=\s*"enforced"' "$f" && pass "files bucket: public access prevention enforced" || fail "files bucket: PAP is not enforced"
grep -qE 'predefined_acl|default_acl|allUsers|allAuthenticatedUsers' "$TFD/050-gcs-files/"*.tf && fail "a public/ACL grant appears in 050" || pass "no ACL or allUsers grant in 050"
# the Docs section's bucket (051): private like 050, the hub reads, no CORS
f="$TFD/051-gcs-docs/03-docs-bucket.tf"
grep -qE '^\s*uniform_bucket_level_access\s*=\s*true' "$f" && pass "docs bucket: uniform bucket-level access on" || fail "docs bucket: uniform access is not true"
grep -qE '^\s*public_access_prevention\s*=\s*"enforced"' "$f" && pass "docs bucket: public access prevention enforced" || fail "docs bucket: PAP is not enforced"
grep -qE 'predefined_acl|default_acl|allUsers|allAuthenticatedUsers|cors' "$TFD/051-gcs-docs/"*.tf && fail "a public/ACL/CORS grant appears in 051" || pass "no ACL, allUsers or CORS in 051"
# spec 075 repo-edit: plus objectUser on the .edits/ overlays ONLY (an IAM
# condition), so the hub can never write the published tree
[[ "$(cat "$TFD"/051-gcs-docs/*.tf | grep -cE '^resource "google_storage_bucket_iam_member"')" == 2 ]] \
  && grep -qE '^\s*role\s*=\s*"roles/storage.objectViewer"' "$TFD/051-gcs-docs/04-hub-reader.tf" \
  && [[ "$(grep -cE '^\s*role\s*=\s*"roles/storage.objectUser"' "$TFD/051-gcs-docs/04-hub-reader.tf")" == 1 ]] \
  && grep -qF 'expression  = "resource.name.startsWith(\"projects/_/buckets/${google_storage_bucket.docs.name}/objects/.edits/\")"' "$TFD/051-gcs-docs/04-hub-reader.tf" \
  && pass "051: the hub SA reads (objectViewer) and writes only .edits/ (conditional objectUser)" || fail "051 bindings are not the hub's objectViewer + .edits/-only objectUser"
# the workspace docs buckets (052, spec 075 T006): one per workspace, private
# like 051, VERSIONED (no git behind them), the hub reads and writes
f="$TFD/052-gcs-workspace-docs/03-workspace-docs-buckets.tf"
grep -qE '^\s*for_each\s*=\s*toset\(var\.workspaces\)' "$f" && pass "052: one bucket per cnf workspace" || fail "052: the buckets are not for_each over var.workspaces"
grep -qE '^\s*uniform_bucket_level_access\s*=\s*true' "$f" && pass "workspace docs buckets: uniform bucket-level access on" || fail "workspace docs buckets: uniform access is not true"
grep -qE '^\s*public_access_prevention\s*=\s*"enforced"' "$f" && pass "workspace docs buckets: public access prevention enforced" || fail "workspace docs buckets: PAP is not enforced"
grep -A1 -E '^\s*versioning \{' "$f" | grep -E '^\s*enabled\s*=\s*true' >/dev/null && pass "workspace docs buckets: versioning on" || fail "workspace docs buckets: versioning is not on"
grep -qE '^\s*force_destroy\s*=\s*false' "$f" && pass "workspace docs buckets: force_destroy false" || fail "workspace docs buckets: force_destroy is not false"
grep -qE 'predefined_acl|default_acl|allUsers|allAuthenticatedUsers|cors' "$TFD/052-gcs-workspace-docs/"*.tf && fail "a public/ACL/CORS grant appears in 052" || pass "no ACL, allUsers or CORS in 052"
[[ "$(cat "$TFD"/052-gcs-workspace-docs/*.tf | grep -cE '^resource "google_storage_bucket_iam_(member|binding|policy)"')" == 1 ]] \
  && grep -qE '^\s*role\s*=\s*"roles/storage.objectAdmin"' "$TFD/052-gcs-workspace-docs/04-hub-object-admin.tf" \
  && grep -qE '^\s*member\s*=\s*"serviceAccount:\$\{var.hub_runtime_sa_account_id\}@' "$TFD/052-gcs-workspace-docs/04-hub-object-admin.tf" \
  && pass "052: the hub SA reads and writes (one objectAdmin binding per bucket), nothing else" || fail "052 bindings are not exactly the hub's objectAdmin"
# the blog's picture bucket (054, spec 111 T006b, Q4 (a)): private like 051,
# no public IAM, wf 30's WIF deploy SA (016) reads it and nothing else
f="$TFD/054-gcs-blog-media/03-media-bucket.tf"
grep -qE '^\s*uniform_bucket_level_access\s*=\s*true' "$f" && pass "blog media bucket: uniform bucket-level access on" || fail "blog media bucket: uniform access is not true"
grep -qE '^\s*public_access_prevention\s*=\s*"enforced"' "$f" && pass "blog media bucket: public access prevention enforced" || fail "blog media bucket: PAP is not enforced"
grep -qE '^\s*force_destroy\s*=\s*false' "$f" && pass "blog media bucket: force_destroy false" || fail "blog media bucket: force_destroy is not false"
public_grant='predefined_acl|default_acl|allUsers|allAuthenticatedUsers|cors'
grep -qE "$public_grant" "$TFD/054-gcs-blog-media/"*.tf && fail "a public/ACL/CORS grant appears in 054" || pass "no ACL, allUsers or CORS in 054"
grep -qE "$public_grant" <<<'  member = "allUsers"' && pass "CONTROL: a planted allUsers member is caught" || fail "CONTROL: the 054 public-grant grep misses allUsers"
[[ "$(cat "$TFD"/054-gcs-blog-media/*.tf | grep -cE '^resource "google_(storage_bucket_iam_(member|binding|policy)|project_iam_[a-z_]+)"')" == 1 ]] \
  && grep -qE '^\s*role\s*=\s*"roles/storage.objectViewer"' "$TFD/054-gcs-blog-media/04-deploy-reader.tf" \
  && grep -qE '^\s*member\s*=\s*"serviceAccount:\$\{var.deploy_sa_account_id\}@' "$TFD/054-gcs-blog-media/04-deploy-reader.tf" \
  && pass "054: the deploy SA reads (one objectViewer binding), nothing else" || fail "054 bindings are not exactly the deploy SA's objectViewer"
for env in dev prd; do
  m="$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/054-gcs-blog-media.vars.tfvars"
  grep -qx "media_bucket_name = \"csi-spl-$env-blog-media\"" "$m" && grep -qx "deploy_sa_account_id = \"csi-spl-$env-fb-deploy\"" "$m" \
    && pass "$env blog media bucket is csi-spl-$env-blog-media, read by csi-spl-$env-fb-deploy" || fail "$env 054 tfvars"
done
# the boxes' nightly state bucket (056, owner t1 d80ed72c): private, 30-day
# lifecycle delete, versioning off; the box writer SA may only CREATE objects
# (no read, no delete) and the project SA may only mint its tokens (no key)
f="$TFD/056-gcs-box-state/03-state-bucket.tf"
grep -qE '^\s*uniform_bucket_level_access\s*=\s*true' "$f" && pass "box state bucket: uniform bucket-level access on" || fail "box state bucket: uniform access is not true"
grep -qE '^\s*public_access_prevention\s*=\s*"enforced"' "$f" && pass "box state bucket: public access prevention enforced" || fail "box state bucket: PAP is not enforced"
grep -qE '^\s*force_destroy\s*=\s*false' "$f" && pass "box state bucket: force_destroy false" || fail "box state bucket: force_destroy is not false"
grep -A2 -E '^\s*versioning\s*\{' "$f" | grep -E '^\s*enabled\s*=\s*false' >/dev/null && pass "box state bucket: versioning off" || fail "box state bucket: versioning is not off"
grep -qE '^\s*age\s*=\s*var.retention_days' "$f" && grep -qE '^\s*type\s*=\s*"Delete"' "$f" \
  && pass "box state bucket: lifecycle deletes at retention_days" || fail "box state bucket: no retention_days delete rule"
grep -qE "$public_grant" "$TFD/056-gcs-box-state/"*.tf && fail "a public/ACL/CORS grant appears in 056" || pass "no ACL, allUsers or CORS in 056"
w="$TFD/056-gcs-box-state/04-box-writer.tf"
rw="$TFD/056-gcs-box-state/06-box-shared-rw.tf"
[[ "$(cat "$TFD"/056-gcs-box-state/*.tf | grep -cE '^resource "google_(storage_bucket_iam_(member|binding|policy)|project_iam_[a-z_]+|service_account_iam_[a-z_]+)"')" == 3 ]] \
  && grep -qE '^\s*role\s*=\s*"roles/storage.objectCreator"' "$w" \
  && grep -qE '^\s*role\s*=\s*"roles/iam.serviceAccountTokenCreator"' "$w" \
  && grep -qE '^\s*member\s*=\s*"serviceAccount:\$\{var.project_sa_email\}"' "$w" \
  && ! grep -qE 'objectViewer|objectAdmin|objectUser|legacyBucket' "$w" "$TFD/056-gcs-box-state/03-state-bucket.tf" \
  && pass "056: outside shared/ the box writer only creates objects; the project SA only mints its tokens" || fail "056 bindings are not exactly objectCreator + tokenCreator + the shared/ grant"
# the RW mount (owner t1 151d85fc msg ec950b4b): objectAdmin for the writer,
# ONLY under <shared_prefix>/ (every clause of the condition names it)
cond="$(sed -n '/expression/,/\]/p' "$rw")"
scoped='${var.shared_prefix}/\")'
grep -qE '^\s*role\s*=\s*"roles/storage.objectAdmin"' "$rw" && grep -qE '^\s*condition\s*\{' "$rw" \
  && [[ "$(grep -c 'startsWith' <<<"$cond")" == 3 && "$(grep 'startsWith' <<<"$cond" | grep -cF "$scoped")" == 3 ]] \
  && pass "056: the writer's objectAdmin is conditioned on shared_prefix/ in every clause" || fail "056 shared/ grant is not prefix-scoped: $cond"
[[ "$(grep -cF "$scoped" <<<'      "resource.name.startsWith(\"projects/_/buckets/${var.state_bucket_name}/objects/\")",')" == 0 ]] \
  && pass "CONTROL: a clause without the shared prefix is not counted" || fail "CONTROL: the prefix-clause grep counts an unscoped clause"
grep -qE 'objectViewer|objectAdmin|objectUser|legacyBucket' <<<'  role = "roles/storage.objectViewer"' && pass "CONTROL: a planted reader role in 056 is caught" || fail "CONTROL: the 056 reader-role grep misses objectViewer"
for env in dev prd; do
  m="$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/056-gcs-box-state.vars.tfvars"
  grep -qx "state_bucket_name = \"csi-spl-$env-box-state\"" "$m" && grep -qx "writer_sa_account_id = \"csi-spl-$env-box-state\"" "$m" \
    && grep -qx "retention_days = 30" "$m" && grep -qx "project_sa_email = \"csi-spl-$env@csi-spl-$env.iam.gserviceaccount.com\"" "$m" \
    && grep -qx 'shared_prefix = "shared"' "$m" \
    && pass "$env box state bucket is csi-spl-$env-box-state, 30 days, written by csi-spl-$env-box-state" || fail "$env 056 tfvars"
done
# No secret may reach tf state: no password, no generated secret, no secret
# VERSION, no SA key anywhere in the terraform tree. One exception, the
# owner's (msg 8d767855, SPL-5457): the billing SA's key in 002-gcp-billing-sa
# (no-keys-in-tf.tst.sh holds the same exception with its controls).
state_secrets=$(grep -oE 'resource "(random_password|google_secret_manager_secret_version|google_service_account_key|google_sql_user)"' "$TFD"/*/*.tf \
  | sed "s#^$TFD/##" | grep -vx '002-gcp-billing-sa/[0-9a-z-]*\.tf:resource "google_service_account_key"' || true)
[[ -n "$state_secrets" ]] \
  && fail "a state-borne secret resource appears in src/terraform: $(tr '\n' ' ' <<<"$state_secrets")" \
  || pass "no password, secret version, SQL user or SA key resource in any step (but the billing SA key of 002)"
# M3 WUI Hosting (016/019): copy sibling-prj/csi-rel Hosting shape, not the shop.
[[ -d "$TFD/016-firebase-deploy-iam" && -d "$TFD/019-firebase-static-site" ]] \
  && pass "016 and 019 WUI firebase steps exist" || fail "016/019 WUI firebase steps missing"
grep -qE 'credentials\s*=\s*file\(' "$TFD"/016-firebase-deploy-iam/*.tf "$TFD"/019-firebase-static-site/*.tf \
  && fail "016/019 bake a credentials file() path" || pass "016/019 use ADC (no credentials file())"
grep -qiE 'wordpress|recaptcha' "$TFD"/016-firebase-deploy-iam/*.tf "$TFD"/019-firebase-static-site/*.tf \
  && fail "016/019 still carry shop entities" || pass "016/019 have no shop entities"
for env in dev prd; do
  v="$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/016-firebase-deploy-iam.vars.tfvars"
  grep -qx "deploy_sa_account_id = \"csi-spl-$env-fb-deploy\"" "$v" && pass "$env firebase deploy SA is csi-spl-$env-fb-deploy" || fail "$env firebase deploy SA id"
  grep -qx "site_id = \"csi-spl-$env-site\"" "$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/019-firebase-static-site.vars.tfvars" \
    && pass "$env firebase site_id is csi-spl-$env-site" || fail "$env firebase site_id"
done
for env in dev prd; do
  v="$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/030-cloud-run-hub.vars.tfvars"
  mx="$(yq -r '.env.hub.cloud_run.max_instances' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")"
  grep -qx "max_instances                = $mx" "$v" && pass "$env hub max_instances = cnf $mx" || fail "$env hub max_instances is not cnf $mx"
  grep -qx 'ingress                      = "all"' "$v" && pass "$env hub ingress is all (owner 2026-09-19: csi-rel domain mappings, no LB)" || fail "$env hub ingress is not all"
  grep -qx 'min_instances                = 1' "$v" && pass "$env hub min_instances = 1 (M1)" || fail "$env hub min_instances is not 1"
  grep -q "\"SPOOL_HUB_FILES_BUCKET\": \"csi-spl-$env-files\"" "$v" && pass "$env hub env names the 050 bucket" || fail "$env SPOOL_HUB_FILES_BUCKET is not csi-spl-$env-files"
  # the exact key: SPOOL_HUB_DB_DSN_EPOCH (017 T029 roll trigger) is a plain env var on purpose
  grep -E '^environment_variables ' "$v" | grep '"SPOOL_HUB_DB_DSN":' >/dev/null && fail "$env DSN is a plain env var" || pass "$env DSN is not a plain env var"
  grep -E '^secret_environment_variables ' "$v" | grep '"SPOOL_HUB_DB_DSN": "csi-spl-hub-db-dsn"' >/dev/null && pass "$env DSN comes from Secret Manager" || fail "$env DSN is not a secret_environment_variable"
  grep -q "^files_bucket_name = \"csi-spl-$env-files\"" "$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/050-gcs-files.vars.tfvars" && pass "$env files bucket is csi-spl-$env-files" || fail "$env files bucket name"
  d="$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/051-gcs-docs.vars.tfvars"
  grep -qx "docs_bucket_name = \"csi-spl-$env-docs\"" "$d" && grep -qx "hub_runtime_sa_account_id = \"csi-spl-hub-$env\"" "$d" \
    && pass "$env docs bucket is csi-spl-$env-docs, read by csi-spl-hub-$env" || fail "$env 051 tfvars"
  w="$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/052-gcs-workspace-docs.vars.tfvars"
  grep -qx "bucket_prefix = \"csi-spl-$env-docs-\"" "$w" && grep -qx "hub_runtime_sa_account_id = \"csi-spl-hub-$env\"" "$w" \
    && grep -qE '^workspaces = \["t1"' "$w" \
    && pass "$env workspace docs buckets are csi-spl-$env-docs-<slug> from t1 on, for csi-spl-hub-$env" || fail "$env 052 tfvars"
  # spec 075: the hub names each workspace's bucket from the same 052 prefix
  grep -q "\"SPOOL_HUB_WORKSPACE_DOCS_BUCKET\": \"csi-spl-$env-docs-{tenant}\"" "$v" \
    && pass "$env hub env names the 052 buckets csi-spl-$env-docs-{tenant}" || fail "$env SPOOL_HUB_WORKSPACE_DOCS_BUCKET is not csi-spl-$env-docs-{tenant}"
  grep -q publish_enabled "$d" && fail "$env 051 tfvars carry publish_enabled (a cnf gate, not a tfvar)" || pass "$env publish_enabled stays out of the 051 tfvars"
  # the hub is pointed at the bucket only once publish_enabled is true (after the 051 apply)
  # publish_enabled is read like the cnf merge does: the env file wins, else
  # all.env.yaml (9d86549d3 set it in all.env.yaml only; reading the env file
  # alone saw null and failed the env that the hub correctly points at).
  pe="$(yq '.env.steps."051-gcs-docs".publish_enabled' "$APP_ROOT/csi-spl-cnf/csi-spl/$env.env.yaml" 2>/dev/null)"
  [[ "$pe" == true || "$pe" == false ]] || pe="$(yq '.env.steps."051-gcs-docs".publish_enabled' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" 2>/dev/null)"
  if [[ "$pe" == true ]]; then
    grep -q "\"SPOOL_HUB_DOCS_BUCKET\": \"csi-spl-$env-docs\"" "$v" && pass "$env hub env names the 051 bucket" || fail "$env publish_enabled but SPOOL_HUB_DOCS_BUCKET is not csi-spl-$env-docs"
  else
    grep -q SPOOL_HUB_DOCS_BUCKET "$v" && fail "$env hub env names the docs bucket before publish_enabled" || pass "$env hub env has no docs bucket until publish_enabled"
  fi
  # 017 T029: the schema owner's DSN has its own 040 slot, and the hub never sees it
  grep -qx 'owner_dsn_secret_id = "csi-spl-hub-db-owner-dsn"' "$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/040-cloud-sql-postgres.vars.tfvars" \
    && pass "$env 040 renders the owner DSN slot" || fail "$env 040 lacks owner_dsn_secret_id"
  grep -q 'csi-spl-hub-db-owner-dsn' "$v" && fail "$env 030 references the owner DSN secret (injected or granted to the hub)" \
    || pass "$env 030 never references the owner DSN secret"
done
# SPL-2250 (radar step 4): prd's hub DB is REGIONAL (HA, a standby in a second
# zone); dev stays ZONAL, so dev never pays HA and prd's failover is ~60 s.
grep -qx 'availability_type = "REGIONAL"' "$APP_ROOT/csi-spl-cnf/csi-spl/prd/tf/040-cloud-sql-postgres.vars.tfvars" \
  && pass "prd 040 renders availability_type REGIONAL" || fail "prd 040 is not REGIONAL (SPL-2250)"
grep -qx 'availability_type = "ZONAL"' "$APP_ROOT/csi-spl-cnf/csi-spl/dev/tf/040-cloud-sql-postgres.vars.tfvars" \
  && pass "dev 040 renders availability_type ZONAL" || fail "dev 040 is not ZONAL (HA is prd-only, SPL-2250)"
# SPL-2161 (radar step 2): both envs require Cloud SQL connectors (dev applied
# first; prd's apply waits for the owner's go on its plan). The public IP stays
# (wf 20/45/49 runners and the boxes reach the DB only through the proxy).
for e in dev prd; do
  grep -qx 'connector_enforcement = "REQUIRED"' "$APP_ROOT/csi-spl-cnf/csi-spl/$e/tf/040-cloud-sql-postgres.vars.tfvars" \
    && pass "$e 040 renders connector_enforcement REQUIRED" || fail "$e 040 does not require connectors (SPL-2161)"
done
grep -qE '^ *connector_enforcement *= *var\.connector_enforcement' "$TFD/040-cloud-sql-postgres/03-cloud-sql.tf" \
  && pass "040 wires connector_enforcement from cnf" || fail "040 does not read var.connector_enforcement"
grep -qE '^ *ipv4_enabled *= *true' "$TFD/040-cloud-sql-postgres/03-cloud-sql.tf" \
  && pass "040 keeps the public IP the proxy clients need" || fail "040 dropped ipv4: wf 20/45/49 and the boxes lose the DB"
grep -q 'authorized_networks' "$TFD/040-cloud-sql-postgres/03-cloud-sql.tf" \
  && fail "040 declares an authorized network (raw clients on the public IP)" || pass "040 declares no authorized network"
# SPL-7294: the maintenance window is per env, dev's (Sat 03:00Z) a day
# before prd's (Sun 03:00Z), so a mandatory Google update patches dev first.
mw_dev="$(grep -E '^maintenance_window_(day|hour) ' "$APP_ROOT/csi-spl-cnf/csi-spl/dev/tf/040-cloud-sql-postgres.vars.tfvars" | tr -d ' ' | tr '\n' ,)"
mw_prd="$(grep -E '^maintenance_window_(day|hour) ' "$APP_ROOT/csi-spl-cnf/csi-spl/prd/tf/040-cloud-sql-postgres.vars.tfvars" | tr -d ' ' | tr '\n' ,)"
[[ "$mw_dev" == "maintenance_window_day=6,maintenance_window_hour=3," ]] \
  && pass "dev 040 renders the Sat 03:00Z maintenance window" || fail "dev 040 maintenance window is '$mw_dev', not day 6 hour 3 (SPL-7294)"
[[ "$mw_prd" == "maintenance_window_day=7,maintenance_window_hour=3," ]] \
  && pass "prd 040 renders the Sun 03:00Z maintenance window" || fail "prd 040 maintenance window is '$mw_prd', not day 7 hour 3 (SPL-7294)"
grep -qE '^ *day *= *var\.maintenance_window_day' "$TFD/040-cloud-sql-postgres/03-cloud-sql.tf" \
  && grep -qE '^ *hour *= *var\.maintenance_window_hour' "$TFD/040-cloud-sql-postgres/03-cloud-sql.tf" \
  && pass "040 wires the maintenance window from cnf" || fail "040 hardcodes the maintenance window (SPL-7294)"
# CONTROL for the plain-DSN check: the exact-key grep catches a planted DSN
printf '%s\n' 'environment_variables = {"SPOOL_HUB_DB_DSN_EPOCH": "1", "SPOOL_HUB_DB_DSN": "postgres://x"}' |
  grep -E '^environment_variables ' | grep '"SPOOL_HUB_DB_DSN":' >/dev/null && pass "CONTROL: a planted plain SPOOL_HUB_DB_DSN is caught" \
  || fail "CONTROL: plain-DSN grep misses a planted DSN"
# CONTROL for the check above: the owner slot id is a real string in 040's
# tfvars, so the 030 grep searches for something that exists.
grep -rq 'csi-spl-hub-db-owner-dsn' "$APP_ROOT/csi-spl-cnf/csi-spl/dev/tf/" && pass "CONTROL: the owner slot id appears in the rendered tfvars" \
  || fail "CONTROL: owner slot id not rendered anywhere"

# --- 2c. 017 GitHub WIF (CI deploy identity; no SA JSON key) --------------------
[[ -d "$TFD/017-github-wif-deploy" ]] \
  && pass "017 github WIF step exists" || fail "017-github-wif-deploy missing"
grep -qE 'credentials\s*=\s*file\(' "$TFD"/017-github-wif-deploy/*.tf \
  && fail "017 bakes a credentials file() path" || pass "017 uses ADC (no credentials file())"
grep -qE 'resource "google_service_account_key"' "$TFD"/017-github-wif-deploy/*.tf \
  && fail "017 has an SA key resource" || pass "017 has no SA key resource"
grep -qE 'resource "google_iam_workload_identity_pool"' "$TFD"/017-github-wif-deploy/*.tf \
  && pass "017 creates a WIF pool" || fail "017 has no WIF pool"
grep -qE 'attribute_condition' "$TFD"/017-github-wif-deploy/*.tf \
  && pass "017 pins trust with attribute_condition" || fail "017 has no attribute_condition"
# The deploy SA must be one 017 creates: binding WIF to an SA nobody made
# fails at apply (the owner SA <project>@<project> does not exist here).
grep -qE 'resource "google_service_account" "deploy"' "$TFD"/017-github-wif-deploy/*.tf \
  && pass "017 creates its deploy SA" || fail "017 does not create the deploy SA"
grep -q 'iam.gserviceaccount.com"' "$TFD"/017-github-wif-deploy/03-github-wif.tf \
  && grep -q 'project}@${var.gcp_project}' "$TFD"/017-github-wif-deploy/*.tf \
  && fail "017 still binds the non-existent <project>@<project> SA" || pass "017 binds no <project>@<project> SA"
for role in roles/artifactregistry.writer roles/run.developer roles/iam.serviceAccountUser roles/iam.workloadIdentityUser; do
  grep -q "\"$role\"" "$TFD"/017-github-wif-deploy/*.tf && pass "017 grants $role" || fail "017 lacks $role"
done
grep -qE 'role += "roles/(owner|editor)"' "$TFD"/017-github-wif-deploy/*.tf \
  && fail "017 grants a primitive role" || pass "017 grants no primitive role"
for env in dev prd; do
  v="$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/017-github-wif-deploy.vars.tfvars"
  grep -qx 'github_repository = "csitea/csi-spl"' "$v" \
    && pass "$env WIF github_repository is csitea/csi-spl" || fail "$env WIF github_repository"
  grep -qx "deploy_sa_account_id = \"csi-spl-deploy-$env\"" "$v" \
    && pass "$env deploy SA is csi-spl-deploy-$env" || fail "$env deploy_sa_account_id"
  grep -qx "hub_service_name          = \"csi-spl-hub-$env\"" "$v" \
    && pass "$env 017 targets csi-spl-hub-$env" || fail "$env 017 hub_service_name"
  for api in iamcredentials.googleapis.com sts.googleapis.com; do
    grep -q "\"$api\"" "$APP_ROOT/csi-spl-cnf/csi-spl/$env/tf/001-enable-gcp-services.vars.tfvars" \
      && pass "$env 001 enables $api (017 WIF)" || fail "$env 001 lacks $api"
  done
done

# --- 3. fmt + validate ----------------------------------------------------------
TF="${TF_BIN:-}"
[[ -x "$TF" ]] || TF=$(ls "$HOME"/.local/share/csi-spl/bin/terraform-* 2>/dev/null | sort -V | tail -1)
[[ -x "$TF" ]] || TF=$(command -v terraform 2>/dev/null || true)
if [[ -n "$TF" && -x "$TF" ]]; then
  "$TF" fmt -check -recursive "$PROJ_ROOT/src/terraform" >/dev/null && pass "terraform fmt clean" || fail "terraform fmt -check"
  # A private plugin cache: the shared one is not safe for concurrent inits
  # (measured 2026-09-17: validate failed once in 3 runs during another
  # operator's apply, and passed alone).
  tf_cache="$HOME/.terraform.d/plugin-cache/csi/spl/test-$$"
  # The end-of-run rm below never runs for a killed run (job timeout, Ctrl-C),
  # and each one left ~230 MB: 52 GB of test-<pid> dirs filled / on 2026-09-27.
  # So: an EXIT trap (INT/TERM turned into an exit so it fires), and a sweep of
  # caches whose run is gone, for the SIGKILL that no trap sees. Liveness is
  # /proc/<pid>, not kill -0, which fails on another user's live pid.
  for d in "${tf_cache%/*}"/test-*; do
    pid=${d##*/test-}
    [[ -d "$d" && "$pid" =~ ^[0-9]+$ && ! -d "/proc/$pid" ]] && rm -rf "$d"
  done
  tmp=""
  trap 'rm -rf "$tf_cache" ${tmp:+"$tmp" "$tmp.init.log" "$tmp.validate.log"}' EXIT
  trap 'exit 130' INT TERM
  mkdir -p "$tf_cache"
  # init downloads providers, and that download fails now and then (gate run
  # 36169958635: 019 and 020 failed with csi-spl-iac unchanged since the
  # green run before it). Up to three inits; the output of the last one is
  # kept so a real failure explains itself instead of vanishing into /dev/null.
  tf_init() {
    local dir=$1 log=$2 i
    for i in 1 2 3; do
      TF_PLUGIN_CACHE_DIR="$tf_cache" "$TF" -chdir="$dir" init -backend=false -input=false -no-color >"$log" 2>&1 && return 0
      sleep $((i * 5))
    done
    return 1
  }
  for step in "$PROJ_ROOT"/src/terraform/*/; do
    tmp=$(mktemp -d); cp -r "$step." "$tmp/"
    if ! tf_init "$tmp" "$tmp.init.log"; then
      fail "validate $(basename "$step") (init failed 3x)"; tail -5 "$tmp.init.log" | sed 's/^/      /'
    elif "$TF" -chdir="$tmp" validate -no-color >"$tmp.validate.log" 2>&1; then
      pass "validate $(basename "$step")"
    else
      fail "validate $(basename "$step")"; tail -8 "$tmp.validate.log" | sed 's/^/      /'
    fi
    rm -rf "$tmp" "$tmp.init.log" "$tmp.validate.log"
  done
  # Control (T070): a step with a planted undeclared reference must NOT validate.
  tmp=$(mktemp -d); cp -r "$PROJ_ROOT/src/terraform/016-firebase-deploy-iam/." "$tmp/"
  printf '%s\n' 'output "t070_control" {' '  value = var.t070_planted_undeclared' '}' >"$tmp/99-t070-control.tf"
  if tf_init "$tmp" "$tmp.init.log" \
     && ! "$TF" -chdir="$tmp" validate -no-color >/dev/null 2>&1; then
    pass "control: validate rejects a planted undeclared reference"
  else
    fail "control: validate accepted (or could not init) a planted broken step, so every validate PASS above proves nothing"
  fi
  rm -rf "$tmp" "$tmp.init.log"
  # the per-run cache is private to this run; left behind it leaked ~230 MB a
  # run (26 GB / 112 dirs under the CI runner by 2026-09-25)
  rm -rf "$tf_cache"
else
  skip "no terraform (TF_BIN, \$HOME/.local/share/csi-spl/bin/terraform-*, PATH)"
fi

if [[ "$fails" -eq 0 && "$skipped" -gt 0 ]]; then
  echo "PARTIAL: $(basename "$0") -- $skipped check(s) SKIPPED under SPL_TF_ALLOW_SKIP=1, not validated"; exit 0
fi
[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
