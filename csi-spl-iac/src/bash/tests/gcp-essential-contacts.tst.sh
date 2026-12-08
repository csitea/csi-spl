#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_gcp_essential_contacts_{list,set}, offline (gcloud stubbed):
#   1. list: read-only, prints the contacts, every call pinned to the SA + org.
#   2. list: API off / no org role -> rc 1 and the hint that unblocks it.
#   3. set, API off: DRY_RUN says it would enable and stops; DRY_RUN=0 enables
#      and stops there (no contact read or written in the same run).
#   4. set, no contact: DRY_RUN creates nothing; DRY_RUN=0 creates the four.
#   5. set, contact lacks some: update to the union, nothing dropped, no create.
#   6. set, contact has all four: no write (idempotent).
#   7. refusals: no address, bad DRY_RUN, two contacts for the address, no org.
#   8. set, create/update denied: rc 1 and the same org-admin grant line as list.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
L="$PROJ_ROOT/src/bash/run/gcp-essential-contacts-list.func.sh"
S="$PROJ_ROOT/src/bash/run/gcp-essential-contacts-set.func.sh"
require_action "$L"
require_action "$S"
unset DRY_RUN ACCOUNT GCP_ACCOUNT ENV ESSENTIAL_CONTACT_EMAIL ESSENTIAL_CONTACT_LANGUAGE
export GCP_ORG_ID=111222333
SA=o-a-prd@o-a-prd.iam.gserviceaccount.com
do_log() { echo "$*"; }
do_gcp_spl_proj_id() { export PROJ_ID="o-a-${ENV}"; }
do_gcp_pin_account() { export GCP_ACCOUNT=$SA; }
do_gcp_org_id() { printf '%s' "${GCP_ORG_ID:-}"; }
mkdir -p "$T/bin"
cat >"$T/bin/gcloud" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$T/gcloud.log"
case "\$*" in
  *"services list"*) printf '%b' "\${STUB_ENABLED:-essentialcontacts.googleapis.com\n}" ;;
  *"essential-contacts list"*)
    [[ -n "\${STUB_LIST_ERR:-}" ]] && { echo "\${STUB_LIST_ERR}" >&2; exit 1; }
    [[ -n "\${STUB_WARN:-}" ]] && echo "WARNING: \${STUB_WARN}" >&2
    printf '%s' "\${STUB_CONTACTS:-[]}" ;;
  *"essential-contacts create"*|*"essential-contacts update"*)
    [[ -n "\${STUB_WRITE_ERR:-}" ]] && { echo "\${STUB_WRITE_ERR}" >&2; exit 1; } ;;
esac
exit 0
STUB
chmod +x "$T/bin/gcloud"
export PATH="$T/bin:$PATH"
# shellcheck disable=SC1090,SC1091
source "$PROJ_ROOT/lib/bash/funcs/gcp-essential-contacts.func.sh"
# shellcheck disable=SC1090
source "$L"
# shellcheck disable=SC1090
source "$S"
ADDR=ops@example.com
c1() { printf '[{"name":"organizations/111222333/contacts/7","email":"%s","notificationCategorySubscriptions":%s,"languageTag":"en"}]' "$1" "$2"; }
writes() { grep -cE '^(services enable|essential-contacts (create|update))' "$T/gcloud.log"; }

# --- 1. list ------------------------------------------------------------------
: >"$T/gcloud.log"
out=$(STUB_WARN='a newer gcloud exists' STUB_CONTACTS="$(c1 "$ADDR" '["BILLING"]')" do_gcp_essential_contacts_list 2>&1); rc=$?
(( rc == 0 )) && grep -qP '^7\tops@example.com\tBILLING\ten' <<<"$out" \
  && pass "list prints id, email, categories, language (a gcloud stderr warning does not spoil the JSON)" || fail "list: rc=$rc out=$out"
grep -qx "essential-contacts list --organization=111222333 --account=$SA --format=json" "$T/gcloud.log" \
  && pass "list reads the org as the prd SA (ENV defaults to prd)" || fail "list call: $(cat "$T/gcloud.log")"
[[ "$(writes)" == 0 ]] && pass "list writes nothing" || fail "list wrote: $(cat "$T/gcloud.log")"

# --- 2. list failures carry the unblocking hint ---------------------------------
out=$(STUB_LIST_ERR='PERMISSION_DENIED: denied' do_gcp_essential_contacts_list 2>&1); rc=$?
(( rc == 1 )) && grep -qF "add-iam-policy-binding 111222333 --member=serviceAccount:$SA --role=roles/essentialcontacts.admin --account=<org-admin>" <<<"$out" \
  && pass "no org role: rc 1 and the one owner command" || fail "denied: rc=$rc out=$out"
out=$(STUB_LIST_ERR='reason: SERVICE_DISABLED' do_gcp_essential_contacts_list 2>&1); rc=$?
(( rc == 1 )) && grep -q 'API is off on o-a-prd' <<<"$out" \
  && pass "API off: rc 1 and the enable hint" || fail "disabled: rc=$rc out=$out"

# --- 3. set, API off ----------------------------------------------------------
: >"$T/gcloud.log"
out=$(STUB_ENABLED='iam.googleapis.com\n' ESSENTIAL_CONTACT_EMAIL=$ADDR do_gcp_essential_contacts_set 2>&1); rc=$?
(( rc == 0 )) && grep -q 'DRY_RUN would run: gcloud services enable essentialcontacts.googleapis.com --project=o-a-prd' <<<"$out" \
  && [[ "$(writes)" == 0 ]] && pass "API off, dry run: says it would enable, enables nothing" || fail "api dry: rc=$rc out=$out"
: >"$T/gcloud.log"
STUB_ENABLED='iam.googleapis.com\n' ESSENTIAL_CONTACT_EMAIL=$ADDR DRY_RUN=0 do_gcp_essential_contacts_set >/dev/null 2>&1; rc=$?
(( rc == 0 )) && grep -qx "services enable essentialcontacts.googleapis.com --project=o-a-prd --account=$SA" "$T/gcloud.log" \
  && pass "API off, DRY_RUN=0: enables it on the SA's own project" || fail "no enable: rc=$rc $(cat "$T/gcloud.log")"
! grep -q 'essential-contacts' "$T/gcloud.log" \
  && pass "API just enabled: no contact read or written in the same run" || fail "touched contacts: $(cat "$T/gcloud.log")"

# --- 4. set, no contact yet ---------------------------------------------------
: >"$T/gcloud.log"
out=$(ESSENTIAL_CONTACT_EMAIL=$ADDR do_gcp_essential_contacts_set 2>&1); rc=$?
(( rc == 0 )) && grep -q 'DRY_RUN would run: gcloud essential-contacts create' <<<"$out" && [[ "$(writes)" == 0 ]] \
  && pass "no contact, dry run: creates nothing" || fail "create dry: rc=$rc out=$out"
: >"$T/gcloud.log"
ESSENTIAL_CONTACT_EMAIL=$ADDR DRY_RUN=0 do_gcp_essential_contacts_set >/dev/null 2>&1
grep -qx "essential-contacts create --email=$ADDR --notification-categories=technical,security,suspension,legal --language=en --organization=111222333 --account=$SA" "$T/gcloud.log" \
  && pass "no contact, DRY_RUN=0: creates it for the four categories" || fail "no create: $(cat "$T/gcloud.log")"

# --- 5. set, contact lacks some -----------------------------------------------
: >"$T/gcloud.log"
STUB_CONTACTS="$(c1 OPS@example.com '["BILLING","TECHNICAL"]')" ESSENTIAL_CONTACT_EMAIL=$ADDR DRY_RUN=0 do_gcp_essential_contacts_set >/dev/null 2>&1
grep -qx "essential-contacts update 7 --notification-categories=billing,legal,security,suspension,technical --organization=111222333 --account=$SA" "$T/gcloud.log" \
  && ! grep -q 'essential-contacts create' "$T/gcloud.log" \
  && pass "existing contact (any case): updated to the union, BILLING kept, no duplicate" || fail "update: $(cat "$T/gcloud.log")"

# --- 6. set, already covered ----------------------------------------------------
: >"$T/gcloud.log"
out=$(STUB_CONTACTS="$(c1 "$ADDR" '["LEGAL","SECURITY","SUSPENSION","TECHNICAL"]')" ESSENTIAL_CONTACT_EMAIL=$ADDR DRY_RUN=0 do_gcp_essential_contacts_set 2>&1); rc=$?
(( rc == 0 )) && grep -q 'nothing to do' <<<"$out" && [[ "$(writes)" == 0 ]] \
  && pass "already covered: no write (idempotent)" || fail "idempotent: rc=$rc out=$out log=$(cat "$T/gcloud.log")"

# --- 7. refusals --------------------------------------------------------------
: >"$T/gcloud.log"
if do_gcp_essential_contacts_set >/dev/null 2>&1; then fail "no address was accepted"; else pass "no address is refused"; fi
[[ ! -s "$T/gcloud.log" ]] && pass "no address: refused before any gcloud call" || fail "called gcloud: $(cat "$T/gcloud.log")"
if ESSENTIAL_CONTACT_EMAIL=$ADDR DRY_RUN=2 do_gcp_essential_contacts_set >/dev/null 2>&1; then fail "DRY_RUN=2 was accepted"; else pass "a bad DRY_RUN is refused"; fi
two="$(c1 "$ADDR" '[]' | sed 's/]$//'),$(c1 "$ADDR" '[]' | sed 's/^\[//')"
: >"$T/gcloud.log"
if STUB_CONTACTS="$two" ESSENTIAL_CONTACT_EMAIL=$ADDR DRY_RUN=0 do_gcp_essential_contacts_set >/dev/null 2>&1; then fail "two contacts were accepted"; else pass "two contacts for the address are refused"; fi
[[ "$(writes)" == 0 ]] && pass "two contacts: nothing written" || fail "wrote: $(cat "$T/gcloud.log")"
if GCP_ORG_ID='' do_gcp_essential_contacts_list >/dev/null 2>&1; then fail "no org id was accepted"; else pass "no org id is refused"; fi

# --- 8. set, write denied -----------------------------------------------------
GRANT="add-iam-policy-binding 111222333 --member=serviceAccount:$SA --role=roles/essentialcontacts.admin --account=<org-admin>"
out=$(STUB_WRITE_ERR='PERMISSION_DENIED: denied' ESSENTIAL_CONTACT_EMAIL=$ADDR DRY_RUN=0 do_gcp_essential_contacts_set 2>&1); rc=$?
(( rc == 1 )) && grep -q 'FATAL creating the contact.*PERMISSION_DENIED' <<<"$out" && grep -qF "$GRANT" <<<"$out" \
  && pass "create denied: rc 1, the gcloud error and the org-admin grant line" || fail "create denied: rc=$rc out=$out"
out=$(STUB_WRITE_ERR='PERMISSION_DENIED: denied' STUB_CONTACTS="$(c1 "$ADDR" '["BILLING"]')" ESSENTIAL_CONTACT_EMAIL=$ADDR DRY_RUN=0 do_gcp_essential_contacts_set 2>&1); rc=$?
(( rc == 1 )) && grep -q 'FATAL updating the contact 7.*PERMISSION_DENIED' <<<"$out" && grep -qF "$GRANT" <<<"$out" \
  && pass "update denied: rc 1, the gcloud error and the org-admin grant line" || fail "update denied: rc=$rc out=$out"

(( fails == 0 )) && echo "PASS: all" || { echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1; }
