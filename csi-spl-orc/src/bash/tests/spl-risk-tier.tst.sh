#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the risk tier of a change (spec 208 section 3.3, SPL-9257): one
#          path list, csi-spl-cnf/csi-spl/risk-tiers.yaml, read by
#          do_spl_risk_tier and spl_review_high_risk. The real table and, for
#          the diffs, a sandbox repo. No network, no hub, no live spool.
#   1. a path of every kind has its tier; a path no glob names is medium; no
#      path is medium
#   2. the highest tier of any file wins: docs + one auth file is high, docs +
#      code is medium; a cnf change with a rendered terraform value is high,
#      without one medium (owner HUM-10, t1 5749eb85 msg a163211e)
#   3. RED CONTROLS, one per area the owner named (sign-in, billing, database,
#      infrastructure, secrets): with that area's lines out of the table its
#      path is no longer high, so each line of the table is what holds it
#   4. a look-alike neighbour is not high (internal/authx, xcsi-spl-rdb/)
#   5. nothing got weaker: every tracked path the old REVIEW_HIGH_RISK_RX gave
#      two reviewers still gets them; a doc or a plain code path does not
#   6. a table that is missing, has an empty list or a line of another form:
#      no tier, rc 1, and two reviewers, never one by accident
#   7. do_spl_risk_tier on real commits: a rename out of csi-spl-rdb/ is
#      high; a path that is no UTF-8 is still read; an unknown sha is rc 1
#   8. spl_review_high_risk (the pair of do_spl_review_standing): 0 for each
#      area of 3 and for the store, 1 for docs and plain code
#   RISK_TIER_FUNC / REVIEW_STANDING_FUNC point the test at another copy.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset RISK_SHA RISK_REPO RISK_TIERS_CNF
do_log() { echo "$*"; }
export PROJ_PATH="$PROJ_ROOT"
# shellcheck source=../run/spl-risk-tier.func.sh
source "${RISK_TIER_FUNC:-$PROJ_ROOT/src/bash/run/spl-risk-tier.func.sh}"
# shellcheck source=../run/spl-review-standing.func.sh
source "${REVIEW_STANDING_FUNC:-$PROJ_ROOT/src/bash/run/spl-review-standing.func.sh}"
CNF="$APP_ROOT/csi-spl-cnf/csi-spl/risk-tiers.yaml"
IN=csi-spl-api/src/go/spool-hub-api/internal
# is <tier> <path>...: the paths together have the tier
is() {
  local want="$1" got; shift
  got="$(printf '%s\n' "$@" | spl_risk_tier 2>&1)"
  if [[ "$got" == "$want" ]]; then pass "$want: $*"; else fail "want $want, got '$got': $*"; fi
}

# --- 1. a path of every kind --------------------------------------------------
is low csi-spl-doc/specs/x.md
is low README.md
is low csi-spl-orc/src/bash/tests/x.tst.sh
is low csi-spl-orc/src/bash/features/f/tests/test-x.sh
is low "$IN/hub/x_test.go"
is low csi-spl-wui/tests/unit/x.test.mjs
is medium csi-spl-wui/src/pages/index.vue
is medium "$IN/store/x.go"
is medium csi-spl-orc/src/bash/run/spl-push-master.func.sh
is medium some/new/dir/x.bin
is medium ""
AREAS=("schema csi-spl-rdb/src/sql/postgres/spool-hub/0999_x.sql csi-spl-rdb/"
  "sign-in $IN/auth/oidc.go internal/auth/"
  "roles $IN/rbac/x.go internal/rbac/"
  "keys $IN/keyd/x.go internal/key"
  "secrets $IN/secretfile/x.go internal/secretfile/"
  "vendor-keys $IN/vendorkey/x.go internal/vendorkey/"
  "billing $IN/billing/billing.go internal/billing/"
  "payments $IN/payments/x.go internal/payments/"
  "auth_* $IN/hub/auth_cors.go **/auth_*.go"
  "*_auth $IN/store/humans_auth.go **/*_auth.go"
  "rbac* $IN/hub/rbac.go **/rbac*.go"
  "*_rbac* $IN/store/humans_rbac_postgres.go **/*_rbac*.go"
  "signin_* csi-spl-api/src/go/spool-hub-api/cmd/spool/signin_relay.go **/signin_*.go"
  "*_signin $IN/store/embed_signin.go **/*_signin.go"
  "vendor_logins* $IN/store/vendor_logins.go **/vendor_logins*.go"
  "role_grants* $IN/store/role_grants_postgres.go **/role_grants*.go"
  "session_revocations* $IN/store/session_revocations.go **/session_revocations*.go"
  "payments* $IN/store/payments_postgres.go **/payments*.go"
  "invoices* $IN/store/invoices_overdue.go **/invoices*.go"
  "*_invoices* $IN/hub/operator_invoices.go **/*_invoices*.go"
  "invoice_reminder* $IN/hub/invoice_reminder.go **/invoice_reminder*.go"
  "terraform csi-spl-iac/src/terraform/030-cloud-run-hub/main.tf src/terraform/"
  "workflows .github/workflows/10_ci-quality.yml .github/workflows/"
  "cnf-terraform csi-spl-cnf/csi-spl/prd/tf/030-cloud-run-hub.vars.tfvars csi-spl-cnf/csi-spl/*/tf/")
for a in "${AREAS[@]}"; do read -r _ p _ <<<"$a"; is high "$p"; done

# --- 2. the highest tier wins -------------------------------------------------
is high csi-spl-doc/x.md csi-spl-orc/src/bash/tests/x.tst.sh "$IN/auth/oidc.go"
is high csi-spl-wui/src/x.vue csi-spl-doc/x.md csi-spl-rdb/x.sql
is medium csi-spl-doc/x.md csi-spl-wui/src/x.vue
is high "$IN/auth/oidc_test.go"
# a settings file is high only with a terraform value change (owner, a163211e)
CNFD=csi-spl-cnf/csi-spl
is high "$CNFD/prd.env.yaml" "$CNFD/prd.env.json" "$CNFD/prd/tf/025-gcp-dns-zone.vars.tfvars"
is medium "$CNFD/all.env.yaml" "$CNFD/dev.env.json" "$CNFD/prd.env.json"

# --- 3. RED CONTROLS: each area is held by its own lines ----------------------
for a in "${AREAS[@]}"; do
  read -r name p cut <<<"$a"
  grep -vE '^ *#' "$CNF" | grep -vF -e "\"$cut" -e "/$cut" >"$T/cut.yaml"
  got="$(RISK_TIERS_CNF="$T/cut.yaml" spl_risk_tier <<<"$p" 2>&1)"
  if [[ "$got" == medium ]]; then pass "3 $name: without its lines in the table $p is medium"
  else fail "3 $name: without its lines $p is '$got', want medium"; fi
done

# --- 4. look-alike neighbours -------------------------------------------------
is medium "$IN/authx/x.go"
is medium xcsi-spl-rdb/x.sql
is medium "x/$IN/auth/x.go"
is medium csi-spl-wui/src/x.mdx
is medium "$IN/repodocs/author.go"
is medium "$IN/hub/author_only.go"
is medium "$IN/hub/doc_author.go"
is medium "$IN/marketing/linkedin_oauth.go"
is medium "$IN/hub/signing_x.go"
is low "$IN/hub/author_only_test.go"

# --- 5. nothing got weaker ----------------------------------------------------
OLD='^csi-spl-rdb/|^csi-spl-api/src/go/spool-hub-api/internal/(store|auth)/|spl-push-master|spl-land-|lane-rebase-tick|land-train'
git -C "$APP_ROOT" ls-files | grep -E "$OLD" >"$T/old.txt"
new="$(spl_risk_rx high)|$(spl_risk_rx pair)"
n="$(grep -c . "$T/old.txt")" miss="$(grep -vE "$new" "$T/old.txt")"
if (( n > 100 )) && [[ -z "$miss" ]]; then pass "5 all $n tracked paths of the old regex still get two reviewers"
else fail "5 $n old paths, no longer paired: ${miss:0:300}"; fi
for p in "$IN/store/x.go" csi-spl-orc/src/bash/run/spl-land-train.func.sh "$IN/billing/x.go"; do
  if spl_risk_pair <<<"$p"; then pass "5 pair: $p"; else fail "5 no pair: $p"; fi
done
for p in csi-spl-doc/x.md csi-spl-wui/src/x.vue ""; do
  if spl_risk_pair <<<"$p"; then fail "5 pair for '$p'"; else pass "5 no pair: '$p'"; fi
done

# --- 6. a table that cannot be read -------------------------------------------
printf 'high: []\nlow:\n  - "**/*.md"\npair:\n  - "a/**"\n' >"$T/empty.yaml"
sed 's,"csi-spl-rdb/\*\*","csi-spl-rdb/(a|b)",' "$CNF" >"$T/form.yaml"
for f in "$T/none.yaml" "$T/empty.yaml" "$T/form.yaml"; do
  out="$(RISK_TIERS_CNF="$f" spl_risk_tier <<<csi-spl-doc/x.md 2>/dev/null)"; rc=$?
  RISK_TIERS_CNF="$f" spl_risk_pair <<<csi-spl-doc/x.md 2>/dev/null; prc=$?
  if (( rc == 1 && prc == 0 )) && [[ -z "$out" ]]; then pass "6 ${f##*/}: no tier (rc 1), two reviewers"
  else fail "6 ${f##*/}: tier '$out' rc $rc, pair rc $prc"; fi
done

# --- 7. real commits ----------------------------------------------------------
R="$T/repo"; G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master -C "$R")
mkdir -p "$R/csi-spl-rdb" && "${G[@]}" init -q
seq 1 40 >"$R/csi-spl-rdb/0001_x.sql"; echo a >"$R/a.txt"
"${G[@]}" add csi-spl-rdb a.txt && "${G[@]}" commit -qm base && "${G[@]}" update-ref refs/remotes/origin/master HEAD
# commit_of <name> <path>: a branch from the base that adds the path; its sha
commit_of() {
  "${G[@]}" switch -q -C "$1" refs/remotes/origin/master --no-track && mkdir -p "$R/$(dirname "$2")" && echo x >"$R/$2" &&
    "${G[@]}" add -- "$2" && "${G[@]}" commit -qm "$1" && "${G[@]}" rev-parse HEAD
}
"${G[@]}" switch -q -C mv && mkdir -p "$R/csi-spl-doc" && "${G[@]}" mv csi-spl-rdb/0001_x.sql csi-spl-doc/x.md && "${G[@]}" commit -qm mv
out="$(RISK_REPO="$R" RISK_SHA="$("${G[@]}" rev-parse HEAD)" do_spl_risk_tier)"
if [[ "$out" == "tier=high pair=yes files=2"* && "$out" == *"high csi-spl-rdb/0001_x.sql"* && "$out" == *"low csi-spl-doc/x.md"* ]]; then
  pass "7 a rename out of csi-spl-rdb/ is high"; else fail "7 rename: $out"; fi
sha="$(commit_of bytes "$IN/auth/"$'\xff.go')"
out="$(RISK_REPO="$R" RISK_SHA="$sha" do_spl_risk_tier)"
if [[ "$out" == "tier=high pair=yes files=1"* ]]; then pass "7 a path that is no UTF-8 is read"; else fail "7 bytes: $out"; fi
out="$(RISK_REPO="$R" RISK_SHA=1234567890123456789012345678901234567890 do_spl_risk_tier)"; rc=$?
if (( rc == 1 )) && [[ "$out" == "FATAL "* ]]; then pass "7 an unknown sha is rc 1"; else fail "7 unknown sha: rc $rc $out"; fi

# --- 8. the pair of do_spl_review_standing ------------------------------------
export REVIEW_STANDING_REPO="$R"
for a in "${AREAS[@]}" "store $IN/store/x.go -"; do
  read -r name p _ <<<"$a"
  if spl_review_high_risk "$(commit_of h "$p")"; then pass "8 $name: two reviewers"; else fail "8 $name: one reviewer for $p"; fi
done
for p in csi-spl-doc/x.md csi-spl-wui/src/x.vue; do
  if spl_review_high_risk "$(commit_of l "$p")"; then fail "8 two reviewers for $p"; else pass "8 one reviewer: $p"; fi
done

echo "spl-risk-tier: ${fails} failure(s)"
exit $((fails > 0))
