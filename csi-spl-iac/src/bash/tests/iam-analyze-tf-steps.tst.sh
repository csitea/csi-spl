#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: iam-analyze.py knows every terraform step that grants a project or
#          service-account role (SPL-7932): the owner is read from the step's
#          .tf and its rendered tfvars, not from a hand list.
#   1. dev and prd fixture dumps, on the REAL .tf and tfvars: each binding
#      steps 030, 053, 055, 056, 061 and 071 grant reads owned by that step;
#      so do the GCS legacy bucket defaults and the Firebase agent, labelled
#   2. CONTROL: near misses stay UNOWNED (one field off: another role,
#      member, service account, project or bucket)
#   3. a synthetic step: comments, locals, literal toset, a grant of another
#      project; what cannot be evaluated is listed, never owned
#   4. the action hands the analyzer its env's tfvars
# No GCP call, no terraform run.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
tmp_dir
PY="$PROJ_ROOT/src/bash/scripts/iam-analyze.py"
CNF_DIR="$APP_ROOT/csi-spl-cnf/csi-spl"

# dump <project> <out> : stdin "policy|role|member" lines -> a dump
dump() {
  python3 -I - "$1" "$2" <<PY
import json, sys
pol = {}
for line in """$(cat)""".split("\n"):
    if line.strip():
        res, role, member = line.split("|")
        pol.setdefault(res, {"bindings": []})["bindings"].append({"role": role, "members": [member]})
json.dump({"project": sys.argv[1], "as": "a", "tag": "t", "taken_utc": "z", "policies": pol}, open(sys.argv[2], "w"))
PY
}
# row <report> <policy|role|member> : "<owner step> | <flag>" of that binding
row() {
  local res role member; IFS='|' read -r res role member <<<"$2"
  awk -F' [|] ' -v r="| $res" -v o="$role" -v m="\`$member\`" '$1==r && $2==o && $3==m {print $4 " | " $5}' <<<"$1"
}
sa() { echo "serviceAccount:$1@$2.iam.gserviceaccount.com"; }

# --- 1 + 2: the real steps, per env -------------------------------------------
for env in dev prd; do
  P="csi-spl-$env" hub="csi-spl-hub-$env" TC=roles/iam.serviceAccountTokenCreator
  yq -o json '.' "$CNF_DIR/$env.env.yaml" >"$T/cnf.json" || fail "1. $env: no cnf"
  owned="030-cloud-run-hub hub_cloudtranslate_user|project|roles/cloudtranslate.user|$(sa "$hub" "$P")
030-cloud-run-hub hub_self_sign|sa:$hub@$P.iam.gserviceaccount.com|$TC|$(sa "$hub" "$P")
053-gcs-public-dataset export_cloudsql_client|project|roles/cloudsql.client|$(sa "$P-pd-export" "$P")
055-gcp-kms-marketing kms_check_token_creator|sa:$hub@$P.iam.gserviceaccount.com|$TC|$(sa "$P" "$P")
056-gcs-box-state project_sa_token_creator|sa:$P-box-state@$P.iam.gserviceaccount.com|$TC|$(sa "$P" "$P")
071-gcp-evlog-reader-sa evlog_reader_logging_viewer|project|roles/logging.viewer|$(sa spl-evlog-reader "$P")
GCS legacy bucket default|bucket:files|roles/storage.legacyBucketOwner|projectOwner:$P
GCS legacy bucket default|bucket:files|roles/storage.legacyBucketOwner|projectEditor:$P
GCS legacy bucket default|bucket:files|roles/storage.legacyBucketReader|projectViewer:$P
GCS legacy bucket default|bucket:files|roles/storage.legacyObjectOwner|projectOwner:$P
GCS legacy bucket default|bucket:files|roles/storage.legacyObjectOwner|projectEditor:$P
GCS legacy bucket default|bucket:files|roles/storage.legacyObjectReader|projectViewer:$P
Google-managed (Firebase Admin SDK service agent)|project|roles/firebase.sdkAdminServiceAgent|$(sa firebase-adminsdk-ab1cd "$P")"
  # 061 is applied in dev only: prd has no tfvars value for it
  [[ $env == dev ]] && owned+="
061-gcp-vm-wine-box wine|project|roles/logging.logWriter|$(sa "$P-wine-box" "$P")
061-gcp-vm-wine-box wine|project|roles/monitoring.metricWriter|$(sa "$P-wine-box" "$P")
061-gcp-vm-wine-box tunnel_reader|project|projects/$P/roles/wineBoxTunnelReader|user:tester@example.com"

  near="project|roles/editor|$(sa "$hub" "$P")
project|roles/cloudtranslate.admin|$(sa "$hub" "$P")
project|roles/cloudtranslate.user|$(sa intruder "$P")
project|roles/cloudsql.client|$(sa "$P-pd-publish" "$P")
project|roles/cloudsql.client|$(sa "$P-pd-export" other-project)
project|$TC|$(sa "$hub" "$P")
project|roles/logging.admin|$(sa spl-evlog-reader "$P")
project|projects/$P/roles/someOtherRole|user:tester@example.com
project|roles/viewer|user:tester@example.com
project|roles/logging.logWriter|$(sa "$P-wine-box2" "$P")
project|roles/owner|$(sa firebase-adminsdk-ab1cd "$P")
project|$TC|$(sa firebase-adminsdk-ab1cd "$P")
project|roles/owner|user:tester@example.com
project|roles/firebase.sdkAdminServiceAgent|$(sa firebase-adminsdk-ab1cd other-project)
project|roles/firebase.sdkAdminServiceAgent|$(sa firebase-adminsdk-ab1cd-x "$P")
project|roles/storage.legacyBucketOwner|projectOwner:$P
bucket:files|roles/storage.legacyBucketOwner|projectViewer:$P
bucket:files|roles/storage.legacyBucketOwner|projectOwner:other-project
bucket:files|roles/storage.legacyBucketReader|allUsers
sa:$hub@$P.iam.gserviceaccount.com|$TC|$(sa intruder "$P")
sa:$P-box-state@$P.iam.gserviceaccount.com|$TC|$(sa "$hub" "$P")"
  [[ $env == prd ]] && near+="
project|projects/$P/roles/wineBoxTunnelReader|user:tester@example.com"

  { cut -d'|' -f2- <<<"$owned"; echo "$near"; } | dump "$P" "$T/$env.json"
  out=$(IAM_TFVARS_DIR="$CNF_DIR/$env/tf" python3 "$PY" "$T/cnf.json" "$T/$env.json" 2>&1)
  while IFS='|' read -r want b; do
    got=$(row "$out" "$b")
    [[ "$got" == "$want"* && "$got" != *UNOWNED* && "$got" != *"no tf step"* ]] && pass "1. $env: $b -> $want" \
      || fail "1. $env: $b: want '$want', got '$got'"
  done <<<"$owned"
  while read -r b; do
    [[ "$(row "$out" "$b")" == "UNOWNED |"*"no tf step owns it"* ]] && pass "2. $env CONTROL: $b stays UNOWNED" \
      || fail "2. $env CONTROL: $b: got '$(row "$out" "$b")'"
  done <<<"$near"
  [[ $env == prd ]] && continue
  [[ "$(row "$out" "project|projects/$P/roles/wineBoxTunnelReader|user:tester@example.com")" == *USER-HELD*"member set at plan time (TF_VAR_iap_members): check who"* ]] \
    && pass "1. a plan-time member is owned by role only, and flagged to check who" || fail "1. the plan-time member is not flagged"
done

# --- 3: a synthetic step ---------------------------------------------------------
tf="$T/tf" tv="$T/tfvars"; mkdir -p "$tf/900-a" "$tf/901-b" "$tf/902-c" "$tv"
cat >"$tf/900-a/main.tf" <<'TF'
# resource "google_project_iam_member" "commented" { role = "roles/commented" }
/* resource "google_project_iam_member" "blocked" {
  role = "roles/commented"
} */
locals {
  who = "x-${var.id}@${var.gcp_project}.iam.gserviceaccount.com" # a "quoted" } comment
}
resource "google_service_account" "s" {
  account_id  = var.id
  description = "a } brace, a # hash and ${join(", ", ["{"])}"
}
resource "google_project_iam_member" "lit" {
  for_each = toset(["roles/one", "roles/two"])
  project  = var.gcp_project
  role     = each.value
  member   = "serviceAccount:${google_service_account.s.email}"
  condition {
    role = "roles/nested"
  }
}
resource "google_project_iam_member" "loc" {
  project = var.gcp_project
  role    = "roles/three"
  member  = "serviceAccount:${local.who}"
}
resource "google_project_iam_member" "late_predefined" {
  for_each = toset(var.people)
  project  = var.gcp_project
  role     = "roles/editor"
  member   = each.value
}
resource "google_project_iam_member" "hard" {
  project = var.gcp_project
  role    = "roles/four"
  member  = format("serviceAccount:%s", var.id)
}
TF
for s in 901-b 902-c; do sed 's/roles\/one/roles\/elsewhere/' "$tf/900-a/main.tf" >"$tf/$s/main.tf"; done
printf 'gcp_project = "x-y-dev"\nid = "sid"\n' >"$tv/900-a.vars.tfvars"
printf 'gcp_project = "other"\nid = "sid"\n' >"$tv/901-b.vars.tfvars"   # 902-c: no tfvars in this env
echo '{"env":{"gcp":{"gcp_project":"x-y-dev"}}}' >"$T/cnf3.json"
S=$(sa sid x-y-dev)
dump x-y-dev "$T/3.json" <<<"project|roles/one|$S
project|roles/two|$S
project|roles/three|$(sa x-sid x-y-dev)
project|roles/nested|$S
project|roles/commented|$S
project|roles/elsewhere|$S
project|roles/four|$S
project|roles/editor|user:p@example.com"
out=$(IAM_TF_ROOT="$tf" IAM_TFVARS_DIR="$tv" python3 "$PY" "$T/cnf3.json" "$T/3.json" 2>&1)
for b in "lit|project|roles/one|$S" "lit|project|roles/two|$S" "loc|project|roles/three|$(sa x-sid x-y-dev)"; do
  [[ "$(row "$out" "${b#*|}")" == "900-a ${b%%|*} |"* ]] && pass "3. ${b#*|} -> 900-a ${b%%|*}" || fail "3. ${b#*|}: got '$(row "$out" "${b#*|}")'"
done
for r in nested commented elsewhere four; do
  [[ "$(row "$out" "project|roles/$r|$S")" == UNOWNED* ]] && pass "3. CONTROL: roles/$r is UNOWNED" || fail "3. CONTROL: roles/$r: got '$(row "$out" "project|roles/$r|$S")'"
done
[[ "$(row "$out" "project|roles/editor|user:p@example.com")" == UNOWNED* ]] && pass "3. CONTROL: a plan-time member of a predefined role is UNOWNED" || fail "3. CONTROL: plan-time predefined role read owned"
grep -qF '| 900-a hard | cannot evaluate format(' <<<"$out" && grep -qF '| 900-a late_predefined | var.people is not set |' <<<"$out" \
  && pass "3. what cannot be evaluated is listed with its reason" || fail "3. unresolved list: $(tail -8 <<<"$out")"
out=$(IAM_TFVARS_DIR="$T/nope" python3 "$PY" "$T/cnf3.json" "$T/3.json" 2>&1); rc=$?
[[ $rc -ne 0 ]] && pass "3. a tfvars dir that is not there fails (rc=$rc)" || fail "3. a missing tfvars dir passed"
out=$(env -u IAM_TFVARS_DIR python3 "$PY" "$T/cnf3.json" "$T/3.json" 2>&1)
grep -q 'IAM_TFVARS_DIR is unset' <<<"$out" && pass "3. without IAM_TFVARS_DIR the report says the steps were not read" || fail "3. silent without IAM_TFVARS_DIR"

# --- 4: the action ----------------------------------------------------------------
A="$PROJ_ROOT/src/bash/run/gcp-audit-iam.func.sh"
grep -qE 'IAM_TFVARS_DIR="\$tfvars" python3 "\$py"' "$A" && grep -qF 'tfvars="$APP_PATH/$ORG-$APP-cnf/$ORG-$APP/$ENV/tf"' "$A" \
  && pass "4. the action passes its env's tfvars dir" || fail "4. the action does not pass IAM_TFVARS_DIR"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
