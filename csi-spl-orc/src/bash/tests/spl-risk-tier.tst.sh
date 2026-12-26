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
#      high, so is a deleted file; a path that is no UTF-8 is still read; an
#      unknown sha is rc 1
#   8. spl_review_high_risk (the pair of do_spl_review_standing): 0 for each
#      area of 3 and for the store, 1 for docs and plain code; a stale
#      origin/master is fetched first (W2: a high commit landed since is not
#      this change's); a failed fetch or an unknown sha is two reviewers
#   9. the Python reader (delivery graph, risk.py) and this one give the same
#      tier: for every row of the shared table tests/risk_tier_paths.tsv of
#      the delivery graph (its test_units.py reads the same rows) and for
#      every tracked path of the repo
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
  # the gates of the hub and the store under another name (W1 of the first review)
  "join_tokens* $IN/hub/join_tokens_operator.go internal/hub/join_tokens*.go"
  "store-join_tokens* $IN/store/join_tokens_postgres.go internal/store/join_tokens*.go"
  "fleet_enrol* $IN/hub/fleet_enrol.go internal/hub/fleet_enrol*.go"
  "store-fleet_enrol* $IN/store/fleet_enrol.go internal/store/fleet_enrol*.go"
  "ws $IN/hub/ws.go internal/hub/ws.go"
  "box_lock_routes* $IN/hub/box_lock_routes.go internal/hub/box_lock_routes*.go"
  # the files SPL-9257 left unjudged, each read (SPL-9586)
  "box_lock $IN/hub/box_lock.go internal/hub/box_lock.go"
  "store-box_locks* $IN/store/box_locks_expected.go internal/store/box_locks*.go"
  "join_token_channels $IN/hub/join_token_channels.go internal/hub/join_token_channels.go"
  "human-keys $IN/hub/keys.go internal/hub/keys.go"
  "store-human_keys* $IN/store/human_keys.go internal/store/human_keys*.go"
  "vendor_keys* $IN/hub/vendor_keys.go internal/hub/vendor_keys*.go"
  "vendor_key_lease* $IN/hub/vendor_key_lease.go internal/hub/vendor_key_lease*.go"
  "store-vendor_key* $IN/store/vendor_keys.go internal/store/vendor_key*.go"
  "embed_jwt* $IN/hub/embed_jwt.go internal/hub/embed_jwt*.go"
  "sign_in_emails* $IN/hub/sign_in_emails.go internal/hub/sign_in_emails*.go"
  "store-sign_in_emails* $IN/store/sign_in_emails.go internal/store/sign_in_emails*.go"
  "member_password_reset* $IN/hub/member_password_reset.go internal/hub/member_password_reset*.go"
  "store-password_reset $IN/store/password_reset.go internal/store/password_reset.go"
  "upload_token* $IN/hub/upload_token.go internal/hub/upload_token*.go"
  "resolve $IN/hub/resolve.go internal/hub/resolve.go"
  "privacy* $IN/hub/privacy.go internal/hub/privacy*.go"
  "operator $IN/hub/operator.go internal/hub/operator.go"
  "operator_workspaces* $IN/hub/operator_workspaces.go internal/hub/operator_workspaces*.go"
  "store-operator_workspaces $IN/store/operator_workspaces.go internal/store/operator_workspaces.go"
  "actas $IN/hub/actas.go internal/hub/actas.go"
  "channel_operator $IN/hub/channel_operator.go internal/hub/channel_operator.go"
  # the web UI's sign-in pages and this list itself (owner HUM-10, t1 5749eb85 msg a066e062)
  "wui-login csi-spl-wui/src/pages/login.vue csi-spl-wui/src/pages/login.vue"
  "wui-reset-password csi-spl-wui/src/pages/reset-password.vue csi-spl-wui/src/pages/reset-password.vue"
  "wui-verify-email csi-spl-wui/src/pages/verify-email.vue csi-spl-wui/src/pages/verify-email.vue"
  "wui-NativeAuthForm csi-spl-wui/src/components/NativeAuthForm.vue csi-spl-wui/src/components/NativeAuthForm.vue"
  "wui-SocialAuthButtons csi-spl-wui/src/components/SocialAuthButtons.vue csi-spl-wui/src/components/SocialAuthButtons.vue"
  "wui-SigninRelayPanel csi-spl-wui/src/components/SigninRelayPanel.vue csi-spl-wui/src/components/SigninRelayPanel.vue"
  "wui-ChangePasswordForm csi-spl-wui/src/components/ChangePasswordForm.vue csi-spl-wui/src/components/ChangePasswordForm.vue"
  "wui-SignInEmailsPanel csi-spl-wui/src/components/SignInEmailsPanel.vue csi-spl-wui/src/components/SignInEmailsPanel.vue"
  "wui-useAuthClient csi-spl-wui/src/composables/useAuthClient.ts csi-spl-wui/src/composables/useAuthClient.ts"
  "wui-auth-client csi-spl-wui/src/utils/auth-client.mjs csi-spl-wui/src/utils/auth-client.mjs"
  "wui-auth-client-core csi-spl-wui/src/utils/auth-client-core.mjs csi-spl-wui/src/utils/auth-client-core.mjs"
  "wui-signin-relay csi-spl-wui/src/utils/signin-relay.mjs csi-spl-wui/src/utils/signin-relay.mjs"
  "risk-list csi-spl-cnf/csi-spl/risk-tiers.yaml csi-spl-cnf/csi-spl/risk-tiers.yaml"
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
# the sign-in pages' frame (wallpaper, logo, theme, language) is looks only
is medium csi-spl-wui/src/layouts/login.vue
is medium csi-spl-wui/src/pages/login-x.vue
is low "$IN/hub/author_only_test.go"
# a plain hub or store file stays medium, also next to a named gate
for p in hub/topic_pause.go hub/workspace_tokens.go hub/vendor_token.go hub/ws_maxlife.go hub/wsdoc_tree.go \
  hub/operator_deploys.go hub/server.go store/topic_pause.go store/workspace_tokens.go; do is medium "$IN/$p"; done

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
"${G[@]}" switch -q -C del refs/remotes/origin/master --no-track && "${G[@]}" rm -q csi-spl-rdb/0001_x.sql && "${G[@]}" commit -qm del
out="$(RISK_REPO="$R" RISK_SHA="$("${G[@]}" rev-parse HEAD)" do_spl_risk_tier)"
if [[ "$out" == "tier=high pair=yes files=1"* ]]; then pass "7 a deleted file counts"; else fail "7 deleted: $out"; fi
sha="$(commit_of bytes "$IN/auth/"$'\xff.go')"
out="$(RISK_REPO="$R" RISK_SHA="$sha" do_spl_risk_tier)"
if [[ "$out" == "tier=high pair=yes files=1"* ]]; then pass "7 a path that is no UTF-8 is read"; else fail "7 bytes: $out"; fi
out="$(RISK_REPO="$R" RISK_SHA=1234567890123456789012345678901234567890 do_spl_risk_tier)"; rc=$?
if (( rc == 1 )) && [[ "$out" == "FATAL "* ]]; then pass "7 an unknown sha is rc 1"; else fail "7 unknown sha: rc $rc $out"; fi

# --- 8. the pair of do_spl_review_standing ------------------------------------
export REVIEW_STANDING_REPO="$R"
git -c init.defaultBranch=master init -q --bare "$T/origin.git" && "${G[@]}" remote add origin "$T/origin.git" &&
  "${G[@]}" push -q origin refs/remotes/origin/master:refs/heads/master
for a in "${AREAS[@]}" "store $IN/store/x.go -"; do
  read -r name p _ <<<"$a"
  if spl_review_high_risk "$(commit_of h "$p")"; then pass "8 $name: two reviewers"; else fail "8 $name: one reviewer for $p"; fi
done
for p in csi-spl-doc/x.md csi-spl-wui/src/x.vue; do
  if spl_review_high_risk "$(commit_of l "$p")"; then fail "8 two reviewers for $p"; else pass "8 one reviewer: $p"; fi
done

# W2: master moved on by a high commit, the plain change is on top of it, this clone's origin/master is the old one
old="$("${G[@]}" rev-parse refs/remotes/origin/master)"
"${G[@]}" push -q origin "$(commit_of landed csi-spl-rdb/0002_y.sql):refs/heads/master"
"${G[@]}" switch -q -C plain landed && echo x >"$R/plain.txt" && "${G[@]}" add plain.txt && "${G[@]}" commit -qm plain
sha="$("${G[@]}" rev-parse HEAD)"; "${G[@]}" update-ref refs/remotes/origin/master "$old"
if spl_review_high_risk "$sha"; then fail "8 a stale origin/master: two reviewers for a plain change"; else pass "8 a stale origin/master is fetched: one reviewer for a plain change"; fi
if spl_review_high_risk 1234567890123456789012345678901234567890 >/dev/null 2>&1; then pass "8 an unknown sha: two reviewers"; else fail "8 an unknown sha: one reviewer"; fi
"${G[@]}" remote set-url origin "$T/gone.git"
if spl_review_high_risk "$sha" >/dev/null 2>&1; then pass "8 the fetch of origin master fails: two reviewers"; else fail "8 a failed fetch: one reviewer"; fi

# --- 9. the Python and the Bash reading -----------------------------------------
PYDIR="$PROJ_ROOT/lib/python/delivery-graph"
# py_tiers: `<tier> <path>` for each NUL-ended path on stdin, by risk.py (its
# package __init__ needs langgraph, which the box has not: the module alone)
py_tiers() {
  python3 -c '
import sys, types
d = sys.argv[1]
pkg = types.ModuleType("delivery_graph"); pkg.__path__ = [d + "/delivery_graph"]
sys.modules["delivery_graph"] = pkg
from delivery_graph import risk
for p in sys.stdin.buffer.read().decode("utf-8", "surrogateescape").split("\0"):
    if p:
        sys.stdout.buffer.write((risk.classify([p]) + " " + p + "\n").encode("utf-8", "surrogateescape"))
' "$PYDIR"
}
# sh_tiers: the same by spl_risk_rx, as do_spl_risk_tier prints it
sh_tiers() {
  local high low p; local -x LC_ALL=C
  high="$(spl_risk_rx high)" && low="$(spl_risk_rx low)" || return 1
  while IFS= read -r -d '' p; do
    if [[ "$p" =~ $high ]]; then echo "high $p"; elif [[ "$p" =~ $low ]]; then echo "low $p"; else echo "medium $p"; fi
  done
}
n=0
while IFS=$'\t' read -r want p; do
  [[ -n "$want" && "$want" != "#"* ]] || continue
  n=$((n + 1)); got="$(spl_risk_tier <<<"$p")"
  [[ "$got" == "$want" ]] || fail "9 $p: want $want, got $got"
done <"$PYDIR/tests/risk_tier_paths.tsv"
if (( n > 50 )); then pass "9 the $n rows of risk_tier_paths.tsv read"; else fail "9 only $n rows in risk_tier_paths.tsv"; fi
git -C "$APP_ROOT" ls-files -z | py_tiers >"$T/py.txt"; git -C "$APP_ROOT" ls-files -z | sh_tiers >"$T/sh.txt"
n="$(grep -c . "$T/sh.txt")"
if (( n > 5000 )) && cmp -s "$T/py.txt" "$T/sh.txt"; then pass "9 Python and Bash give the same tier for all $n tracked paths"
else fail "9 $n tracked paths: $(diff "$T/py.txt" "$T/sh.txt" | sed -n 1,5p)"; fi

echo "spl-risk-tier: ${fails} failure(s)"
exit $((fails > 0))
