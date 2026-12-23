#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 194 build row B1 (SPL-9140; owner poll b9a1142c Q2 = A):
#          terraform step 072-gcp-drive-sa makes the workspace's dedicated
#          Drive uploader SA and nothing else, statically (no terraform, no
#          network; fast tier):
#   1. exactly one resource: google_service_account.drive, account_id from
#      var.drive_sa_id, count 0 when that id is empty (dev makes nothing).
#      Resource headers are read in any form (quoted or bare labels).
#   2. no GCP IAM at all and no key: no *_iam_member / *_iam_binding /
#      *_iam_policy, no role, no google_service_account_key, no
#      local_file / local_sensitive_file, no module, no *.tf.json (which
#      these checks do not read); no output names a key.
#   3. the cnf: prd.env.yaml sets env.drive.sa_id: drv-csitea, dev.env.yaml
#      and all.env.yaml set no env.drive; all.env.yaml's 001 gcp_services
#      lists drive.googleapis.com once. The renders: prd tfvars carry the id,
#      dev tfvars carry ""; both carry their project, state bucket and prefix
#      terraform/072-gcp-drive-sa; both 001 tfvars enable drive.googleapis.com.
#   4. checkov: the baseline has no row for this step (it must pass clean).
#   5. CONTROLS on a copy of the step: a planted IAM member, a planted IAM
#      binding in bare-label form, a planted google_service_account_key, a
#      missing SA, a dropped count and a planted *.tf.json each fail 1 or 2.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
STEP=072-gcp-drive-sa
SD="$PROJ_ROOT/src/terraform/$STEP"
CNF="$APP_ROOT/csi-spl-cnf/csi-spl"
fails=0
tmp_dir

[[ -d "$SD" ]] && pass "$STEP exists" || { fail "$STEP dir missing"; exit 1; }

# code_of <dir> - every .tf of the step, comments dropped
code_of() { sed -E 's/^[[:space:]]*(#|\/\/).*$//; s/[[:space:]]+(#|\/\/).*$//' "$1"/*.tf; }

# sa_only <dir> - exactly the one SA, its id from the var, gated on an empty id
sa_only() {
  local all got
  all=$(code_of "$1")
  got=$(sed -nE 's/^[[:space:]]*resource[[:space:]]+"?([A-Za-z0-9_-]+)"?[[:space:]]+"?([A-Za-z0-9_-]+)"?.*/\1.\2/p' <<<"$all" | sort | tr '\n' ' ')
  [[ "$got" == 'google_service_account.drive ' ]] || return 1
  grep -qE '^[[:space:]]*account_id[[:space:]]*=[[:space:]]*var\.drive_sa_id$' <<<"$all" || return 1
  grep -qE '^[[:space:]]*count[[:space:]]*=[[:space:]]*var\.drive_sa_id[[:space:]]*==[[:space:]]*""[[:space:]]*\?[[:space:]]*0[[:space:]]*:[[:space:]]*1$' <<<"$all"
}

# no_iam_no_key <dir> - no IAM grant of any kind, no role, no key, no file,
# no module, no *.tf.json, no output naming a key
no_iam_no_key() {
  local all
  compgen -G "$1/*.tf.json" >/dev/null && return 1
  all=$(code_of "$1")
  ! grep -qE '_iam_(member|binding|policy)|^[[:space:]]*role[[:space:]]*=|roles/|google_service_account_key|local_(sensitive_)?file|private_key|^[[:space:]]*module[[:space:]]' <<<"$all" || return 1
  ! awk '/^[[:space:]]*output[[:space:]]/ { o = 1 } o && /key/ { f = 1 } o && /^}/ { o = 0 } END { exit !f }' <<<"$all"
}

sa_only "$SD" && pass "1. one SA (account_id = var.drive_sa_id, count 0 on an empty id), no other resource" \
  || fail "1. the step's resources differ: $(code_of "$SD" | grep -E '^[[:space:]]*(resource|count|account_id)' | tr -s ' ' | paste -sd ';')"
no_iam_no_key "$SD" && pass "2. no IAM member/binding/policy, no role, no key, no key file, no module, no *.tf.json, no key output" \
  || fail "2. the step grants a role or makes a key or a file"

# --- 3. the cnf and the renders ------------------------------------------------
[[ "$(yq -r '.env.drive.sa_id // ""' "$CNF/prd.env.yaml")" == drv-csitea ]] \
  && [[ "$(yq -r '.env.drive // "none"' "$CNF/dev.env.yaml")" == none ]] \
  && [[ "$(yq -r '.env.drive // "none"' "$CNF/all.env.yaml")" == none ]] \
  && pass "3. prd.env.yaml: env.drive.sa_id: drv-csitea; dev and all set no env.drive" || fail "3. env.drive is not prd-only drv-csitea"
[[ "$(yq -r '.env.steps."001-enable-gcp-services".gcp_services[]' "$CNF/all.env.yaml" | grep -cx drive.googleapis.com)" == 1 ]] \
  && pass "3. all.env.yaml 001 gcp_services lists drive.googleapis.com once" || fail "3. all.env.yaml 001 lacks drive.googleapis.com (or lists it twice)"
for e in dev prd; do
  v="$CNF/$e/tf/$STEP.vars.tfvars"; b="$CNF/$e/tf/$STEP.backend-config.tfvars"
  want='drive_sa_id = ""'; [[ $e == prd ]] && want='drive_sa_id = "drv-csitea"'
  grep -qx "$want" "$v" 2>/dev/null && grep -qE "^gcp_project += \"csi-spl-$e\"$" "$v" \
    && grep -qE "^env += \"$e\"$" "$v" && grep -qx "bucket = \"csi-spl-$e-tfstate\"" "$b" 2>/dev/null \
    && grep -qx "prefix = \"terraform/$STEP\"" "$b" \
    && grep -q '"drive.googleapis.com"' "$CNF/$e/tf/001-enable-gcp-services.vars.tfvars" \
    && pass "3. $e render: $want, project csi-spl-$e, its state bucket, prefix terraform/$STEP, 001 enables Drive" \
    || fail "3. $e render: $(cat "$v" "$b" 2>&1)"
done

# --- 4. checkov: no baseline row ------------------------------------------------
! grep -q "/$STEP/" "$PROJ_ROOT/src/terraform/.checkov.baseline" && pass "4. the checkov baseline has no row for $STEP" || fail "4. the checkov baseline lists $STEP"

# --- 5. controls --------------------------------------------------------------------
plant() { rm -rf "$T/s"; cp -r "$SD" "$T/s"; }
plant; printf '\nresource "google_project_iam_member" "x" {\n  project = var.gcp_project\n  role    = "roles/viewer"\n  member  = "serviceAccount:${google_service_account.drive[0].email}"\n}\n' >>"$T/s/03-sa.tf"
! sa_only "$T/s" && ! no_iam_no_key "$T/s" && pass "5. CONTROL: a planted IAM member fails 1 and 2" || fail "5. a planted IAM member passed"
plant; printf '\n  resource google_project_iam_binding b {\n  project = var.gcp_project\n}\n' >>"$T/s/03-sa.tf"
! sa_only "$T/s" && ! no_iam_no_key "$T/s" && pass "5. CONTROL: a planted IAM binding in bare-label form fails 1 and 2" || fail "5. a bare-label binding passed"
plant; printf '\nresource "google_service_account_key" "k" {\n  service_account_id = google_service_account.drive[0].name\n}\n' >>"$T/s/03-sa.tf"
! sa_only "$T/s" && ! no_iam_no_key "$T/s" && pass "5. CONTROL: a planted google_service_account_key fails 1 and 2" || fail "5. a planted key passed"
plant; rm -f "$T/s/03-sa.tf"
! sa_only "$T/s" && pass "5. CONTROL: a missing SA fails 1" || fail "5. a missing SA passed"
plant; sed -i '/^  count/d' "$T/s/03-sa.tf"
! sa_only "$T/s" && pass "5. CONTROL: an SA without the empty-id count (made in dev too) fails 1" || fail "5. a dropped count passed"
plant; echo '{"resource":{"google_project_iam_member":{"x":{}}}}' >"$T/s/09-iam.tf.json"
! no_iam_no_key "$T/s" && pass "5. CONTROL: a planted *.tf.json fails 2" || fail "5. a *.tf.json passed"

[[ $fails -eq 0 ]] && { echo "PASS: all"; exit 0; } || { echo "FAIL: $fails"; exit 1; }
