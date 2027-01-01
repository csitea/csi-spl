#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: specs/024 tenant host actions, hermetic (make, the DB, the cert
#          wait and the probe are stubbed; no GCP, no terraform):
#   1. slug rules = the hub's (reserved labels read from csi-spl-api msg.go)
#   2. cnf edit touches ONLY the mapped_tenants line, keeps every other byte,
#      is idempotent, and add + del round-trip to the original file; the same
#      for the 052 workspaces line (docs buckets)
#   2c. SPL-2278: a new hidden tenant only on the overlay master box (two fake
#      box roots): another box refuses before any write, naming the commands
#   2d. SPL-5015: in GitHub Actions (public logs) every hidden slug is a
#      runner mask before its first line, run through the REAL do_log and
#      tenant_hosts write: an unlisted new one (the CI FATAL names no slug)
#      and a listed one (the reconcile line, the terraform plan lines, the
#      pending -> failed line); a public slug stays readable (CONTROLS)
#   3. the plan gate: no-op / add pass; an Error, a replace, no summary and
#      an in-place update and ANY destroy outside the allow list are refused (CONTROL: the same
#      destroy passes once it is on the allow list)
#   4. provision: render 052 + 019 + 025, plan + provision each through make,
#      the tenant gets its 052 docs bucket (ws-b's Docs 503), then
#      custom domain -> WUI probe -> ready; a plan that destroys another tenant's host
#      is refused BEFORE any do-provision and marks the tenant failed
#   5. reconcile: pending/failed -> add, removing -> del, unpaid held; nothing
#      open -> no make call at all; DRY_RUN touches nothing
#   5a. reconcile: a pending row already mapped is CHECKED only (no make,
#      no cnf) -> ready (ws-c); CHECK_ONLY never applies an unmapped one
#   5a2. SPL-5008: a mapped row whose apply never finished (Firebase: no custom
#      domain, or host / ownership not active) goes back to the apply, at once,
#      without a cert wait, and stays retryable after a refused apply; a live
#      or unreadable domain stays check-only (CONTROLS), the real one-shot read
#   5b. every WUI entry point (052 workspaces, the enabled demo) must be
#      mapped: the reconcile fails naming the missing one (CONTROL: an
#      unmapped demo is caught); LIVE_ENVS="dev prd" also checks the live cnf
#   5c. a host that turns ready is announced once (lease master, cnf channel,
#      owner + cc named); one that was ready already is not
#   6. cnf push from a THROWAWAY worktree lands on a (local, bare) trunk with
#      the history's cnf author, no AI trailer, only the env's cnf paths, over
#      a moved trunk and a dirty unrelated file; the tree that kept the edit
#      ends clean on the trunk; a rejected push and an unpushed local cnf
#      commit both FAIL loudly; provision marks the tenant failed on it
#   5e. spec 158 10.5 (H3): a new hidden row with no placeholder WAITS: no
#      edit, outside apply, pending with its reason, the run green with a
#      visible add done; CONTROL: past HOST_WAIT_LIMIT -> failed, run red
#   5d. SPL-1811: a failed row with no tenants row (deleted) is a remove,
#      never an add; a failed cnf push / apply keeps a removing row removing
#   6a. SPL-1811: the cnf push hands AGENT_ID to the pre-push hook; with a
#      hook and no id it fails before any worktree or commit
#   6b. SPL-6500: the pushed cnf commit carries the six release-note trailers
#      and passes CI's own check (_rn_commit of check-release-note); the log
#      line stays the subject only
#   6c. SPL-8978: a removal's commit names the commit that added the host
#      (Undoes: <sha>, found by the file's content), so the REAL stale-tree
#      part passes it; CONTROLS: the same commit without the line is refused,
#      an add writes no line, a shallow clone gets one WARN and still lands
#   7. deprovision refuses while the tenant row exists; the proxy's log line
#      on stdout never reads as "still exists" (SPL-1811)
#   8. do_spl_tenant_create chains the host only when cnf wui_tenant_hosts is on
#   9. SPL-5875: the cnf commit subject both actions build cites TH_ISSUE and
#      passes the REAL commit-links check (do_spl_commit_links_check, form
#      only); CONTROL: master's keyless subject is refused there. No TH_ISSUE
#      on a real run -> FATAL before any cnf edit, make or push (provision,
#      reconcile, and tenant create before its keys); the dry run names it;
#      CNF_PUSH=0 commits nothing and needs none. SPL-5895: a key whose prefix
#      is not cnf env.hub.commit_issue_prefix (what commit-links reads) is
#      refused the same way, before any change; no prefix in cnf -> FATAL
#  10. SPL-10288: the processes one in_orc call starts are counted, and no case
#      calls a function of a run file that in_orc does not load
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# SPL-8318: spl_private_add refuses a word of the tracked tree, and this file
# names its made-up slugs: search an empty synthetic checkout instead
export SPL_PRIVATE_TREE="$T/word-tree"; git init -q "$SPL_PRIVATE_TREE"
# SPL-1874: the fixture tenants are public; 2b tests the hidden default
export TENANT_VISIBLE=1

for f in spl-tenant-host-provision spl-tenant-host-deprovision spl-tenant-host-reconcile; do
  bash -n "$PROJ_ROOT/src/bash/run/$f.func.sh" || { echo "FAIL: bash -n $f"; exit 1; }
done

# a fake APP_PATH whose cnf is built here, never copied from csi-spl-cnf: a
# live cnf edit (SPL-2947, a steps.052 list) cannot turn this test red (I6,
# SPL-3463). Only the keys the actions read, each in its live shape: the flow
# lists, blank lines, a second `workspaces:` in another step and in marketing.
FAKE="$T/app"
mkdir -p "$FAKE/csi-spl-cnf/csi-spl/dev/tf" "$FAKE/csi-spl-orc"
# the apex tenant is its own id here, so t1 stays an ordinary mapped tenant;
# the WUI entry points are only t1 (5b plants the demo)
cat >"$FAKE/csi-spl-cnf/csi-spl/dev.env.yaml" <<'Y'
env:
  dns:
    # the tenant hosts <tenant>.<fqdn>
    mapped_tenants: [t1]

  steps:
    019-firebase-static-site:
      wui_default_tenant: "apex0"
      wui_tenant_hosts: true

    052-gcs-workspace-docs:
      bucket_prefix: csi-spl-dev-docs-
      workspaces: [t1]

    053-gcs-public-dataset:
      workspaces: [t9]

  demo:
    enabled: false

  marketing:
    workspaces: [t1]
Y
printf 'env:\n  demo:\n    enabled: false\n    workspace: demo\n  tenant_hosts:\n    notify_channel: spool-hub-devel\n  steps:\n    052-gcs-workspace-docs:\n      workspaces: []\n' >"$FAKE/csi-spl-cnf/csi-spl/all.env.yaml"
# the issue key prefix commit-links reads (_spl_cl_cnf: the prd json render)
PRD_JSON="$FAKE/csi-spl-cnf/csi-spl/prd.env.json"
echo '{"env":{"hub":{"commit_issue_prefix":"SPL"}}}' >"$PRD_JSON"
# a lease.conf for the ready notice (5c)
mkdir -p "$T/spool/dispatch"
printf 'LEASE_MASTER=c-902\nLEASE_ENV=prd\nLEASE_TENANT=t1\nASKS_OWNER=HUM-10\n' >"$T/spool/dispatch/lease.conf"
# the rendered twins as tpl-gen would write them for this cnf (the stub make re-renders 019 + 052)
echo 'additional_fqdns = ["t1.dev.example.test"]' >"$FAKE/csi-spl-cnf/csi-spl/dev/tf/019-firebase-static-site.vars.tfvars"
echo 'zone_name = "dev-example-test"' >"$FAKE/csi-spl-cnf/csi-spl/dev/tf/025-gcp-dns-zone.vars.tfvars"
echo 'workspaces = ["t1"]' >"$FAKE/csi-spl-cnf/csi-spl/dev/tf/052-gcs-workspace-docs.vars.tfvars"
ORIG="$T/dev.env.yaml.orig"; cp "$FAKE/csi-spl-cnf/csi-spl/dev.env.yaml" "$ORIG"
CNF="$FAKE/csi-spl-cnf/csi-spl/dev.env.yaml"

# the stub make: logs "<target> <STEP>", answers do-tf-plan with $STUB_PLAN_<step
# prefix> (default No changes), do-provision with Apply complete, and the render
# by writing every cnf tenant into the fake 019 tfvars (what tpl-gen does)
mkdir -p "$T/bin"
cat >"$T/bin/make" <<'S'
#!/usr/bin/env bash
tgt="" step=""
for a in "$@"; do case "$a" in do-*) tgt="$a" ;; STEP=*) step="${a#STEP=}" ;; esac; done
echo "$tgt ${step%%-*}" >>"$STUB_LOG"
# STUB_MAKE_FAIL="<target> <step prefix> <mode>" (4a, SPL-6919): rc75 = the
# seam exits 75; make75 = what GNU make really does when a recipe exits 75
# (its Error 75 line, rc 2); rc2 = a plain broken target
if [[ -n "${STUB_MAKE_FAIL:-}" && "${STUB_MAKE_FAIL% *}" == "$tgt ${step%%-*}" ]]; then
  case "${STUB_MAKE_FAIL##* }" in
    rc75) echo "flock: timeout"; exit 75 ;;
    make75) echo "make: *** [src/make/x.mk:17: $tgt] Error 75"; exit 2 ;;
    rc2) echo "make: *** [src/make/x.mk:17: $tgt] Error 1"; exit 2 ;;
  esac
fi
case "$tgt" in
  do-generate-config-for-step)
    if [[ "$step" == 019-* ]]; then
      hosts=$(yq -r '(.env.dns.mapped_tenants // [])[] | . + ".dev.example.test"' "$STUB_CNF" | jq -R . | jq -cs .)
      echo "additional_fqdns = $hosts" >"$STUB_TFV"
    fi
    if [[ "$step" == 052-* ]]; then
      ws=$(yq -r '(.env.steps."052-gcs-workspace-docs".workspaces // [])[]' "$STUB_CNF" | jq -R . | jq -cs .)
      echo "workspaces = $ws" >"${STUB_TFV%/*}/052-gcs-workspace-docs.vars.tfvars"
    fi ;;
  do-tf-plan) v="STUB_PLAN_${step%%-*}"; printf '%s\n' "${!v:-No changes. Your infrastructure matches the configuration.}" ;;
  do-provision) echo "Apply complete! Resources: 1 added, 0 changed, 0 destroyed." ;;
esac
S
chmod +x "$T/bin/make"
export STUB_LOG="$T/make.log" STUB_CNF="$CNF" STUB_TFV="$FAKE/csi-spl-cnf/csi-spl/dev/tf/019-firebase-static-site.vars.tfvars"

# the run files the cases reach, not all 883 (SPL-10288: 1.4 s and ~50
# processes for each of ~160 calls); case 10 fails on a function of another one
export IN_ORC_RUN="spl-tenant-host-provision spl-tenant-host-reconcile spl-tenant-host-deprovision spl-tenant-host-reserve spl-tenant-create spl-wait-for-firebase-domain spl-commit-links-check"
# run SNIPPET with the orc libs and those run files loaded and the cloud / DB edges stubbed
in_orc() {
  env PATH="$T/bin:$PATH" PROJ_PATH="$FAKE/csi-spl-orc" APP_PATH="$FAKE" ENV=dev SPOOL_ROOT="$T/spool" SPL_TH_NOTIFY_FN=stub_notify GITHUB_ACTIONS= SPOOL_DESK_BOX=sat TH_ISSUE=SPL-1 "$@" bash -c '
    set -uo pipefail
    # REAL_LOG=1: run.sh'"'"'s own do_log (2d: a stub hid what a real line prints)
    if [[ "${REAL_LOG:-0}" == 1 ]]; then eval "$(sed -n "/^do_log() {/,/^}/p; /^_do_log_[a-z_]*() {/,/^}/p" '"$PROJ_ROOT"'/src/bash/run/run.sh)"
    else do_log() { msg="clobbered by do_log"; echo "$*"; }; fi  # the real do_log sets a global msg
    for f in '"$PROJ_ROOT"'/lib/bash/funcs/*.func.sh; do source "$f"; done
    for f in $IN_ORC_RUN; do source '"$PROJ_ROOT"'/src/bash/run/"$f".func.sh || exit 3; done
    command_not_found_handle() { [[ "$1" != @(do|spl|_spl)_* ]] || echo "$1" >>'"$T"'/missing; echo "$1: command not found" >&2; return 127; }
    do_spl_cloud_cnf() { SPL_ORG_APP=csi-spl SPL_FQDN=dev.example.test SPL_CNF=/dev/null SPL_STATE_DIR='"$T"'; mkdir -p "$SPL_STATE_DIR"; }
    do_gcp_pin_account() { GCP_ACCOUNT=sa@example.test; }
    do_gcp_require_live_account() { :; }
    do_require_bin() { :; }
    spl_via_proxy() { case "$1" in _spl_th_open_rows) printf "%s" "${STUB_ROWS:-}" ;; _spl_th_tenant_exists) if [[ -n "${STUB_EXISTS_RAW:-}" ]]; then printf "%s\n" "$STUB_EXISTS_RAW"; else printf "INFO Cloud SQL proxy up\nexists %s\n" "${STUB_EXISTS:-0}"; fi ;; _spl_th_mark_sql) printf "prev %s 1\n" "${STUB_PREV:-pending}" ;; _spl_th_owners_sql) printf "INFO proxy up\n%s" "${STUB_OWNERS-owner HUM-3
}" ;; esac; }
    [[ "${REAL_MARK:-0}" == 1 ]] || spl_th_mark_one() { echo "MARK $1 $2" >>'"$T"'/mark.log; SPL_TH_PREV="${STUB_PREV:-pending}"; }
    [[ "${REAL_PUSH:-0}" == 1 ]] || spl_th_cnf_push() { echo "PUSH $1" >>'"$T"'/mark.log; [[ "${STUB_PUSH_RC:-0}" == 0 ]]; }
    stub_notify() { echo "NOTIFY $ENV $TENANT_ID $DESK_AGENT #$DESK_CHANNEL $DESK_BODY" >>'"$T"'/mark.log; echo "NOTIFY-ENV state=${SPL_STATE_DIR:-} cnf=${SPL_CNF:-} acct=${GCP_ACCOUNT:-}" >>'"$T"'/notify-env.log; }
    do_spl_wait_for_firebase_domain() { [[ "${DOMAIN_READ_ONCE:-0}" == 1 ]] && { echo "INFO proxy noise"; echo "DOMAIN_STATE ${STUB_DOMAIN_STATE:-HOST_ACTIVE OWNERSHIP_ACTIVE CERT_ACTIVE}"; return 0; }; echo "CERT $DOMAIN" >>'"$T"'/mark.log; }
    do_spl_probe_wui_host() { echo "PROBE $HOST" >>'"$T"'/mark.log; }
    eval "$SNIPPET"'
}
reset() { : >"$STUB_LOG"; : >"$T/mark.log"; cp "$ORIG" "$CNF"; }

# --- 1. slug rules ------------------------------------------------------------
MSG="$APP_ROOT/csi-spl-api/src/go/spool-hub-api/internal/msg/msg.go"
go_res=$(sed -n '/^var reservedTenants = map\[string\]bool{/,/^}/p' "$MSG" | grep -oE '"[a-z0-9-]+"' | tr -d '"' | sort | tr '\n' ' ')
sh_res=$(SNIPPET='echo $SPL_TH_RESERVED' in_orc | tail -1 | tr ' ' '\n' | sort | tr '\n' ' ')
[[ -n "$go_res" && "$go_res" == "$sh_res" ]] && pass "reserved labels = msg.go reservedTenants" ||
  fail "reserved labels drift: go [$go_res] sh [$sh_res]"
for bad in "" Acme -acme api www "$(printf 'a%.0s' {1..33})"; do
  SNIPPET='spl_th_valid_slug "$X"' in_orc X="$bad" >/dev/null && fail "slug '$bad' accepted" || pass "slug '$bad' refused"
done
SNIPPET='spl_th_valid_slug acme-2' in_orc >/dev/null && pass "slug acme-2 accepted" || fail "slug acme-2 refused"

# --- 2. cnf edit --------------------------------------------------------------
reset
SNIPPET='spl_th_cnf_set "$C" add newt && spl_th_cnf_set "$C" add newt' in_orc C="$CNF" >"$T/o" 2>&1 || fail "cnf add: $(cat "$T/o")"
d=$(diff "$ORIG" "$CNF" | grep -c '^[<>]')
[[ "$d" == 2 ]] && pass "cnf add changes exactly one line" || fail "cnf add diff has $d lines: $(diff "$ORIG" "$CNF")"
[[ $(yq -r '.env.dns.mapped_tenants | join(",")' "$CNF") == "$(yq -r '.env.dns.mapped_tenants | join(",")' "$ORIG"),newt" ]] &&
  pass "cnf add appends and keeps the existing tenants; a second add is a no-op" || fail "cnf list: $(yq -r '.env.dns.mapped_tenants' "$CNF")"
[[ $(grep -c '^$' "$CNF") == $(grep -c '^$' "$ORIG") ]] && pass "blank lines kept" || fail "blank lines lost"
SNIPPET='spl_th_cnf_set "$C" del newt' in_orc C="$CNF" >/dev/null 2>&1
cmp -s "$ORIG" "$CNF" && pass "add + del round-trips to the original bytes" || fail "round-trip differs: $(diff "$ORIG" "$CNF")"
# --- 2b. SPL-1874: a new tenant is HIDDEN by default ---------------------------
reset
printf 'workspaces:\n  ws-hidden-01: zq-old\n' >"$T/ovl.yaml"
SNIPPET='spl_th_tenant_set "$C" add newh && spl_th_cnf_has "$C" newh && spl_th_docs_has "$C" newh' \
  in_orc C="$CNF" TENANT_VISIBLE=0 SPL_PRIVATE_CNF="$T/ovl.yaml" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && $(yq -r '.env.dns.mapped_tenants[-1]' "$CNF") == ws-hidden-02 ]] && ! grep -q newh "$CNF" &&
  grep -qx '  ws-hidden-02: newh' "$T/ovl.yaml" &&
  pass "2b. a new tenant goes into the cnf as its placeholder, its slug only into the overlay" || fail "2b. hidden add rc=$rc: $(cat "$T/o")"
out=$(SNIPPET='spl_th_mask "cnf(orc): dev tenant host +newh"' in_orc TENANT_VISIBLE=0 SPL_PRIVATE_CNF="$T/ovl.yaml" 2>&1)
[[ "$out" == "cnf(orc): dev tenant host +ws-hidden-02" ]] && pass "2b. the commit message names the placeholder" || fail "2b. mask: $out"
out=$(SNIPPET='spl_th_mask "cnf(orc): dev tenant host -newh (workspace deletion) shop-newh newh-2"' in_orc TENANT_VISIBLE=0 SPL_PRIVATE_CNF="$T/ovl.yaml" 2>&1)
[[ "$out" == "cnf(orc): dev tenant host -ws-hidden-02 (workspace deletion) shop-newh newh-2" ]] && pass "2b. a removal's -<slug> is masked too, a longer name is not" || fail "2b. mask of a removal: $out"
SNIPPET='spl_th_tenant_set "$C" del newh' in_orc C="$CNF" TENANT_VISIBLE=0 SPL_PRIVATE_CNF="$T/ovl.yaml" >/dev/null 2>&1
cmp -s "$ORIG" "$CNF" && pass "2b. del by slug removes the placeholder" || fail "2b. del: $(diff "$ORIG" "$CNF")"
out=$(SNIPPET='spl_th_cnf_set "$C" add newci' in_orc C="$CNF" TENANT_VISIBLE=0 GITHUB_ACTIONS=true SPL_PRIVATE_CNF="$T/ovl.yaml" 2>&1); rc=$?
[[ $rc -ne 0 ]] && ! grep -q newci "$CNF" "$T/ovl.yaml" && pass "2b. CONTROL: CI never adds a hidden tenant" || fail "2b. ci rc=$rc: $out"
out=$(SNIPPET='spl_th_cnf_set "$C" add newno' in_orc C="$CNF" TENANT_VISIBLE=0 2>&1); rc=$?
[[ $rc -ne 0 ]] && ! grep -q newno "$CNF" && grep -q 'private overlay is missing' <<<"$out" &&
  pass "2b. CONTROL: no overlay -> a new tenant is refused, never listed publicly" || fail "2b. no overlay rc=$rc: $out"
# --- 2d. SPL-5015: a hidden slug never reaches the public Actions log ---------
# runner <file>: what the Actions log shows of a step's output - a
# `::add-mask::<v>` line is consumed and hides <v> as *** on every LATER line
# (never on an earlier one), as the runner does
runner() {
  awk 'index($0, "::add-mask::") == 1 { m[++n] = substr($0, 13); next }
       { for (i = 1; i <= n; i++) if (m[i] != "") { while ((p = index($0, m[i])) > 0) $0 = substr($0, 1, p - 1) "***" substr($0, p + length(m[i])) } print }' "$1"
}
# the made-up hidden slugs: zq-hidnew is in no overlay yet, zq-hidold is
# ws-hidden-01; t1 is public and mapped (it must stay readable)
printf 'workspaces:\n  ws-hidden-01: zq-hidold\n' >"$T/ovl-ci.yaml"
ci_rec() { in_orc REAL_LOG=1 REAL_MARK=1 LOG_DIR="$T/log" DRY_RUN=0 TENANT_VISIBLE=0 GITHUB_ACTIONS=true SPL_PRIVATE_CNF="$T/ovl-ci.yaml" "$@"; }
reset
# the add itself, as provision runs it: CI refuses the new hidden slug
SNIPPET='spl_th_tenant_set "$C" add zq-hidnew' ci_rec C="$CNF" >"$T/ci0.raw" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q 'would be a new HIDDEN workspace' "$T/ci0.raw" && ! grep -q zq-hidnew "$CNF" "$T/ovl-ci.yaml" &&
  pass "2d. CI: an unlisted new hidden tenant is refused (the FATAL ran)" || fail "2d. unlisted rc=$rc: $(cat "$T/ci0.raw")"
grep -q zq-hidnew <<<"$(grep 'would be a new HIDDEN workspace' "$T/ci0.raw")" &&
  fail "2d. the CI FATAL itself names the unlisted slug: $(grep 'HIDDEN' "$T/ci0.raw")" ||
  pass "2d. the CI FATAL names no slug, even before the runner masks it (the overlay cannot list it)"
grep -q 'TENANT_VISIBLE=1' <<<"$(grep 'would be a new HIDDEN workspace' "$T/ci0.raw")" &&
  pass "2d. the CI FATAL keeps the operator's instruction" || fail "2d. the CI FATAL lost its instruction: $(grep HIDDEN "$T/ci0.raw")"
# the reconcile never reaches that FATAL: the row waits (spec 158 10.5, H3)
reset
SNIPPET='do_spl_tenant_host_reconcile' ci_rec STUB_ROWS=$'row zq-hidnew pending active on 60\nrow t1 pending active on 60' >"$T/ci1.raw" 2>&1; rc=$?
runner "$T/ci1.raw" >"$T/ci1.log"
[[ $rc -eq 0 ]] && ! grep -q 'would be a new HIDDEN workspace' "$T/ci1.log" && ! grep -q zq-hidnew "$CNF" "$T/ovl-ci.yaml" &&
  pass "2d. CI reconcile: the unlisted new hidden row waits, no FATAL, the run is green" || fail "2d. reconcile unlisted rc=$rc: $(cat "$T/ci1.log")"
grep -n zq-hidnew "$T/ci1.log" && fail "2d. the Actions log shows the unlisted hidden slug (above)" ||
  pass "2d. the Actions log never shows the unlisted hidden slug ($(grep -c . "$T/ci1.log") lines, the reconcile and tenant_hosts lines included)"
grep -q 'wait \[\*\*\*\]' "$T/ci1.log" && grep -q 'tenant_hosts \*\*\* pending -> pending (waits' "$T/ci1.log" && grep -q 'tenant_hosts t1 pending -> ready' "$T/ci1.log" &&
  pass "2d. its reconcile line ran, masked; t1's tenant_hosts line ran in the clear" || fail "2d. the reconcile lines did not run: $(cat "$T/ci1.log")"
grep -q 'check \[t1\]' "$T/ci1.log" && pass "2d. CONTROL: the public t1 stays readable" || fail "2d. t1 was masked too: $(cat "$T/ci1.log")"
# listed: the overlay maps it, the cnf does not list it yet; 052 applies and
# names its buckets, 019 is refused (its lines and summary printed), the row fails
reset
P52=$'  # google_storage_bucket.workspace_docs["zq-hidold"] will be created\n  # google_storage_bucket_iam_member.hub_workspace_docs_object_admin["zq-hidold"] will be created\nPlan: 2 to add, 0 to change, 0 to destroy.'
P19=$'  # google_firebase_hosting_custom_domain.additional["zq-hidold.dev.example.test"] will be created\n│ Error: refused\nPlan: 1 to add, 0 to change, 0 to destroy.'
SNIPPET='do_spl_tenant_host_reconcile' ci_rec STUB_ROWS=$'row zq-hidold pending active on' STUB_PLAN_052="$P52" STUB_PLAN_019="$P19" >"$T/ci2.raw" 2>&1; rc=$?
runner "$T/ci2.raw" >"$T/ci2.log"
[[ $rc -ne 0 ]] && grep -q 'do-provision 052' "$STUB_LOG" && grep -q 'workspace_docs\["\*\*\*"\] will be created' "$T/ci2.log" &&
  grep -q 'hub_workspace_docs_object_admin\["\*\*\*"\]' "$T/ci2.log" && grep -q '^Plan: 1 to add, 0 to change, 0 to destroy\.$' "$T/ci2.log" &&
  grep -q 'tenant_hosts \*\*\* pending -> failed' "$T/ci2.log" && grep -q 'add \[\*\*\*\]' "$T/ci2.log" &&
  pass "2d. CI, listed slug: the reconcile line, the 052 plan lines, the 019 plan + summary and pending -> failed all ran, masked" ||
  fail "2d. listed rc=$rc make=[$(cat "$STUB_LOG")]: $(cat "$T/ci2.log")"
grep -n zq-hidold "$T/ci2.log" && fail "2d. the Actions log shows the listed hidden slug (above)" ||
  pass "2d. the Actions log never shows the listed hidden slug ($(grep -c . "$T/ci2.log") lines)"
grep -q zq-hidold "$CNF" && fail "2d. the public cnf names the listed slug" || pass "2d. the cnf carries ws-hidden-01, never the slug"
# CONTROL: the same run outside Actions registers no mask, and the slug shows
reset
SNIPPET='do_spl_tenant_host_reconcile' ci_rec GITHUB_ACTIONS= STUB_ROWS=$'row zq-hidold pending active on' STUB_PLAN_052="$P52" STUB_PLAN_019="$P19" >"$T/ci3.raw" 2>&1
! grep -q '^::add-mask::' "$T/ci3.raw" && grep -q zq-hidold "$T/ci3.raw" &&
  pass "2d. CONTROL: outside Actions no mask is registered and the operator's log names the slug" || fail "2d. control: $(head -5 "$T/ci3.raw")"
rm -f "$T/tenant-host.lock"  # 2c asserts no lock

# --- 2c. SPL-2278: a new hidden tenant only on the overlay's master box ------
# two fake box roots: sat holds the master overlay, pc a pulled copy of it
mkdir -p "$T/box/sat" "$T/box/pc"
for b in sat pc; do
  printf 'SPOOL_BOX_TAG=%s\nSPOOL_DESK_BOX=%s\n' "$b" "$b" >"$T/box/$b/box.env"
  printf 'workspaces:\n  ws-hidden-01: zq-old\n' >"$T/box/$b/ovl.yaml"
done
on_box() { local b="$1"; shift; in_orc SPOOL_DESK_BOX= SPOOL_BOX_ENV="$T/box/$b/box.env" SPL_PRIVATE_CNF="$T/box/$b/ovl.yaml" TENANT_VISIBLE=0 MARK_DB=0 "$@"; }
reset
out=$(SNIPPET='do_spl_tenant_host_provision' on_box pc TENANT_ID=zq-newpc DRY_RUN=0 2>&1); rc=$?
[[ $rc -ne 0 ]] && cmp -s "$T/box/pc/ovl.yaml" "$T/box/sat/ovl.yaml" && cmp -s "$ORIG" "$CNF" &&
  [[ ! -s "$STUB_LOG" ]] && ! grep -q PUSH "$T/mark.log" && [[ ! -e "$T/tenant-host.lock" ]] &&
  grep -q 'does not hold the master private overlay (box sat)' <<<"$out" &&
  grep -q 'Run it on box sat: cd csi-spl-orc && ENV=dev TENANT_ID=zq-newpc DRY_RUN=0 ./run -a do_spl_tenant_host_provision' <<<"$out" &&
  grep -q 'FROM_BOX=sat ./run -a do_spl_private_overlay_pull' <<<"$out" &&
  pass "2c. a new hidden tenant on a non-master box is refused before the overlay, cnf, lock, push and make, naming the commands" ||
  fail "2c. non-master box rc=$rc ovl-diff=$(diff "$T/box/sat/ovl.yaml" "$T/box/pc/ovl.yaml" | grep -c '^[<>]') make=$(wc -l <"$STUB_LOG"): $out"
out=$(SNIPPET='do_spl_tenant_host_provision' on_box pc TENANT_ID=zq-newpc 2>&1); rc=$?
[[ $rc -ne 0 ]] && grep -q 'does not hold the master private overlay' <<<"$out" && cmp -s "$T/box/pc/ovl.yaml" "$T/box/sat/ovl.yaml" &&
  pass "2c. the DRY_RUN on a non-master box says it would refuse" || fail "2c. dry run on pc rc=$rc: $out"
out=$(SNIPPET='spl_th_cnf_set "$C" add zq-newpc' on_box pc C="$CNF" 2>&1); rc=$?
[[ $rc -ne 0 ]] && cmp -s "$ORIG" "$CNF" && cmp -s "$T/box/pc/ovl.yaml" "$T/box/sat/ovl.yaml" &&
  pass "2c. the cnf edit itself refuses too (reconcile reaches it without the provision entry)" || fail "2c. cnf_set on pc rc=$rc: $out"
out=$(SNIPPET='do_spl_tenant_host_provision' on_box pc TENANT_ID=zq-newpc TENANT_VISIBLE=1 2>&1); rc=$?
[[ $rc -eq 0 ]] && pass "2c. TENANT_VISIBLE=1 (no overlay line) passes on any box" || fail "2c. visible on pc rc=$rc: $out"
out=$(SNIPPET='do_spl_tenant_host_provision' on_box pc TENANT_ID=zq-old 2>&1); rc=$?
[[ $rc -eq 0 ]] && pass "2c. an already hidden tenant (in the pulled overlay) passes on any box" || fail "2c. known hidden on pc rc=$rc: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' on_box sat TENANT_ID=zq-newpc DRY_RUN=0 2>&1); rc=$?
[[ $rc -eq 0 ]] && grep -qx '  ws-hidden-02: zq-newpc' "$T/box/sat/ovl.yaml" && ! grep -q zq-newpc "$CNF" &&
  [[ $(yq -r '.env.dns.mapped_tenants[-1]' "$CNF") == ws-hidden-02 ]] &&
  pass "2c. CONTROL: on the master box the same run adds the overlay line and maps the placeholder" || fail "2c. master box rc=$rc: $out"
out=$(SNIPPET='spl_th_overlay_box_ok zq-x' on_box pc SPL_PRIVATE_MASTER_BOX=pc 2>&1) &&
  pass "2c. SPL_PRIVATE_MASTER_BOX names another master box" || fail "2c. master override: $out"
reset; rm -f "$T/tenant-host.lock"
reset
printf 'env:\n  dns:\n    mapped_tenants:\n      - t1\n' >"$T/block.yaml"
SNIPPET='spl_th_cnf_set "$C" add x' in_orc C="$T/block.yaml" >/dev/null 2>&1 && fail "block-style list edited blindly" || pass "a non flow-style list is refused, not guessed"
# the 052 docs list: only its own line, never another step's `workspaces:`
reset
SNIPPET='spl_th_cnf_set "$C" add newt docs && spl_th_cnf_set "$C" add newt docs' in_orc C="$CNF" >"$T/o" 2>&1 || fail "docs add: $(cat "$T/o")"
d=$(diff "$ORIG" "$CNF" | grep -c '^[<>]')
[[ "$d" == 2 && $(yq -r '.env.steps."052-gcs-workspace-docs".workspaces | join(",")' "$CNF") == "t1,newt" ]] &&
  [[ $(yq -r '.env.dns.mapped_tenants | join(",")' "$CNF") == t1 ]] &&
  pass "docs add changes exactly the 052 workspaces line (mapped_tenants untouched); a second add is a no-op" || fail "docs add diff: $(diff "$ORIG" "$CNF")"
SNIPPET='spl_th_cnf_set "$C" del newt docs' in_orc C="$CNF" >/dev/null 2>&1
cmp -s "$ORIG" "$CNF" && pass "docs add + del round-trips to the original bytes" || fail "docs round-trip differs: $(diff "$ORIG" "$CNF")"
printf 'env:\n  steps:\n    053-x:\n      workspaces: [t1]\n' >"$T/no052.yaml"
SNIPPET='spl_th_cnf_set "$C" add x docs' in_orc C="$T/no052.yaml" >/dev/null 2>&1 && fail "a workspaces line outside 052 was edited" ||
  pass "CONTROL: a \`workspaces:\` line outside 052-gcs-workspace-docs is never edited"

# --- 3. plan gate -------------------------------------------------------------
gate() { SNIPPET='spl_th_plan_gate "$P" "$A"' in_orc P="$1" A="$2" >/dev/null 2>&1; echo $?; }
P_ADD=$'  # google_firebase_hosting_custom_domain.additional["n.dev.example.test"] will be created\nPlan: 1 to add, 0 to change, 0 to destroy.'
P_DEL=$'  # google_firebase_hosting_custom_domain.additional["t1.dev.example.test"] will be destroyed\nPlan: 0 to add, 0 to change, 1 to destroy.'
ALLOW_T1=$'google_firebase_hosting_custom_domain.additional["t1.dev.example.test"]\ngoogle_dns_record_set.cloud_run_mapping["t1/A"]\ngoogle_dns_record_set.cloud_run_mapping["t1/TXT"]'
[[ $(gate "No changes. Your infrastructure matches the configuration." "") == 3 ]] && pass "gate: no changes -> 3" || fail "gate: no changes"
[[ $(gate "$P_ADD" "") == 0 ]] && pass "gate: an add -> apply" || fail "gate: add"
[[ $(gate "$P_DEL" "") == 1 ]] && pass "gate: a destroy not on the allow list -> refused" || fail "gate: foreign destroy passed"
[[ $(gate "$P_DEL" "$ALLOW_T1") == 0 ]] && pass "gate CONTROL: the same destroy on the allow list -> apply" || fail "gate: allowed destroy refused"
[[ $(gate $'  # x must be replaced\nPlan: 1 to add, 0 to change, 1 to destroy.' "$ALLOW_T1") == 1 ]] && pass "gate: a replace -> refused" || fail "gate: replace passed"
[[ $(gate $'│ Error: boom\nPlan: 1 to add, 0 to change, 0 to destroy.' "") == 1 ]] && pass "gate: an Error -> refused" || fail "gate: error passed"
[[ $(gate "Terraform crashed" "") == 1 ]] && pass "gate: no summary -> refused" || fail "gate: no summary passed"
[[ $(gate $'Changes to Outputs:\n  ~ custom_domains = [...]\nYou can apply this plan to save these new output values to the Terraform\nstate, without changing any real infrastructure.' "") == 3 ]] &&
  pass "gate: an outputs-only plan -> no changes (nothing applied)" || fail "gate: outputs-only plan"
[[ $(gate $'  # google_firebase_hosting_custom_domain.default[0] will be updated in-place\nPlan: 1 to add, 1 to change, 0 to destroy.' "$ALLOW_T1") == 1 ]] &&
  pass "gate: an in-place update (e.g. the apex custom domain) -> refused" || fail "gate: in-place update passed"

# --- 4. provision -------------------------------------------------------------
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && cmp -s "$ORIG" "$CNF" && ! grep -q PUSH "$T/mark.log" && grep -q 'then PUSH that cnf to origin/master' <<<"$out" &&
  pass "provision DRY_RUN: no make call, no push, cnf untouched; it names the push it would make" ||
  fail "provision DRY_RUN rc=$rc make=[$(cat "$STUB_LOG")] $out"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 STUB_PLAN_019="$P_ADD" STUB_PLAN_025="$P_ADD" 2>&1); rc=$?
want=$'do-generate-config-for-step 052\ndo-generate-config-for-step 019\ndo-generate-config-for-step 025\ndo-tf-plan 052\ndo-tf-plan 019\ndo-provision 019\ndo-tf-plan 025\ndo-provision 025'
[[ $rc == 0 && "$(cat "$STUB_LOG")" == "$want" ]] && pass "provision: render 052+019+025, then plan (+provision on a change) each, in order" ||
  fail "provision rc=$rc make calls: $(cat "$STUB_LOG") :: $out"
[[ "$(cat "$T/mark.log")" == $'PUSH cnf(orc, SPL-1): dev tenant host +newt (do_spl_tenant_host_provision)\nCERT newt.dev.example.test\nPROBE newt.dev.example.test\nMARK newt ready\nNOTIFY prd t1 c-902 #spool-hub-devel dev: workspace **newt** is live at https://newt.dev.example.test (certificate + WUI probe ok). Owner: HUM-3, cc HUM-10' ]] &&
  pass "provision: cnf pushed BEFORE the apply, then cert wait -> probe -> ready -> one notice" || fail "provision tail: $(cat "$T/mark.log")"
grep -q '"t1.dev.example.test"' "$STUB_TFV" && grep -q '"newt.dev.example.test"' "$STUB_TFV" &&
  pass "rendered 019 keeps t1 next to the new tenant" || fail "rendered tfvars: $(cat "$STUB_TFV")"
TFV52="$FAKE/csi-spl-cnf/csi-spl/dev/tf/052-gcs-workspace-docs.vars.tfvars"
[[ $(yq -r '.env.steps."052-gcs-workspace-docs".workspaces | join(",")' "$CNF") == "t1,newt" ]] && grep -qx 'workspaces = \["t1","newt"\]' "$TFV52" &&
  pass "provision gives the new tenant its 052 docs bucket: cnf workspaces + rendered 052 (ws-b's Docs 503)" ||
  fail "no docs bucket for newt: cnf=$(yq -r '.env.steps."052-gcs-workspace-docs".workspaces' "$CNF") tfvars=$(cat "$TFV52")"
# a tenant already mapped but without a docs bucket (ws-d, demo): the re-run adds the bucket
reset; sed -i 's/^    mapped_tenants: \[t1\]$/    mapped_tenants: [t1, oldt]/' "$CNF"
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=oldt DRY_RUN=0 STUB_PLAN_052="$P_ADD" 2>&1); rc=$?
[[ $rc == 0 ]] && yq -e '.env.steps."052-gcs-workspace-docs".workspaces | any_c(. == "oldt")' "$CNF" >/dev/null &&
  grep -qx 'do-provision 052' "$STUB_LOG" && ! grep -q 'do-provision 019' "$STUB_LOG" &&
  pass "provision of a mapped tenant that lacks its docs bucket adds it and applies 052 only" ||
  fail "mapped tenant w/o bucket rc=$rc make=[$(cat "$STUB_LOG")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 STUB_PLAN_052="$P_DEL" 2>&1); rc=$?
[[ $rc != 0 ]] && ! grep -q do-provision "$STUB_LOG" && grep -q 'MARK newt failed' "$T/mark.log" &&
  pass "provision CONTROL: a 052 plan destroying another tenant's resource is refused before any apply" ||
  fail "provision applied over a 052 destroy rc=$rc: $(cat "$STUB_LOG")"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 STUB_PLAN_019="$P_DEL" 2>&1); rc=$?
[[ $rc != 0 ]] && ! grep -q do-provision "$STUB_LOG" && grep -q 'MARK newt failed' "$T/mark.log" &&
  pass "provision CONTROL: a plan dropping t1's custom domain is refused before any apply, tenant marked failed" ||
  fail "provision applied over a foreign destroy rc=$rc: $(cat "$STUB_LOG") $(cat "$T/mark.log")"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=t1 DRY_RUN=0 2>&1); rc=$?
[[ $rc == 0 ]] && ! grep -q do-provision "$STUB_LOG" && cmp -s "$ORIG" "$CNF" && grep -q 'MARK t1 ready' "$T/mark.log" &&
  pass "provision is idempotent: a mapped tenant = no apply, cnf unchanged, probe -> ready" ||
  fail "idempotent re-run rc=$rc: $(cat "$STUB_LOG") :: $out"

# --- 4a. SPL-6919: a busy tf-runner lock (rc 75) is passed through, not folded -
# into 1; a real failure stays 1. Every make call of the action: the render,
# the plan and the apply.
for c in "do-generate-config-for-step 019|render" "do-tf-plan 019|plan of" "do-provision 019|apply of"; do
  for m in rc75 make75; do
    reset
    out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 STUB_PLAN_019="$P_ADD" STUB_MAKE_FAIL="${c%|*} $m" 2>&1); rc=$?
    [[ $rc == 75 ]] && grep -q "WARN ${c#*|}.*restart lock was busy (rc 75" <<<"$out" && grep -q 'MARK newt failed' "$T/mark.log" &&
      ! grep -q FATAL <<<"$out" && ! grep -q 'do-tf-plan 025' "$STUB_LOG" &&
      pass "4a. ${c%|*} busy ($m): exit 75, a WARN to re-run, no FATAL, nothing after it" ||
      fail "4a. ${c%|*} busy ($m) rc=$rc make=[$(tr '\n' ' ' <"$STUB_LOG")] :: $out"
  done
  reset
  out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 STUB_PLAN_019="$P_ADD" STUB_MAKE_FAIL="${c%|*} rc2" 2>&1); rc=$?
  [[ $rc == 1 ]] && grep -q FATAL <<<"$out" && ! grep -q 'busy' <<<"$out" && grep -q 'MARK newt failed' "$T/mark.log" &&
    pass "4a. CONTROL: ${c%|*} broken (rc 2): exit 1, FATAL, not busy" ||
    fail "4a. ${c%|*} broken rc=$rc :: $out"
done
# the detail the tenant row gets on a busy render (the real spl_th_mark_one, stubbed DB)
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 REAL_MARK=1 STUB_MAKE_FAIL="do-generate-config-for-step 052 make75" 2>&1); rc=$?
[[ $rc == 75 ]] && grep -q 'tenant_hosts newt pending -> failed (render busy (tf-runner restart lock, rc 75): re-run)' <<<"$out" &&
  pass "4a. a busy render marks the row failed with a busy detail (the reconcile retries it)" || fail "4a. busy detail rc=$rc :: $out"

# --- 5. reconcile -------------------------------------------------------------
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_ROWS="" 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q '^open=0$' <<<"$out" && pass "reconcile: nothing open -> open=0, no make call" ||
  fail "reconcile empty rc=$rc: $out"
reset
ROWS=$'\e[2J INFO Cloud SQL proxy up\nrow m2proof1 pending active\nrow p1gone failed active\nrow broke pending unpaid\nrow t1 removing -'
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc STUB_ROWS="$ROWS" 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && cmp -s "$ORIG" "$CNF" && grep -q '^open=3$' <<<"$out" &&
  grep -q 'add \[m2proof1 p1gone\] remove \[t1\]' <<<"$out" && grep -q 'unpaid): broke' <<<"$out" &&
  pass "reconcile DRY_RUN: add pending+failed, remove removing, hold unpaid; nothing touched" || fail "reconcile dry rc=$rc: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc STUB_ROWS=$'row g226arch pending manual off\nrow t1 removing - off' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q '^open=1$' <<<"$out" && grep -q '^apply=1$' <<<"$out" &&
  grep -q 'suspended or archived): g226arch' <<<"$out" && ! grep -q 'add \[g226arch' <<<"$out" &&
  pass "reconcile: a suspended / archived tenant is never provisioned (SPL-697 g226c36f21); its removing row still counts" ||
  fail "reconcile suspended rc=$rc: $out"
rows_sql="$(sed -n '/^_spl_th_open_rows()/,/^}/p' "$PROJ_ROOT/src/bash/run/spl-tenant-host-reconcile.func.sh")"
grep -q 'suspended_at IS NOT NULL OR t.archived_at IS NOT NULL' <<<"$rows_sql" &&
  pass "reconcile: the open-rows read carries suspended_at / archived_at" || fail "open-rows SQL lacks suspended_at / archived_at"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_ROWS="$ROWS" STUB_PLAN_019="$P_DEL" STUB_PLAN_025="$P_ADD" 2>&1); rc=$?
lst=$(yq -r '.env.dns.mapped_tenants | join(",")' "$CNF")
[[ $rc == 0 && "$lst" == "m2proof1,p1gone" ]] && grep -q 'do-provision 019' "$STUB_LOG" &&
  [[ "$(sort "$T/mark.log" | grep MARK)" == $'MARK m2proof1 ready\nMARK p1gone ready\nMARK t1 removed' ]] &&
  pass "reconcile: cnf = [m2proof1,p1gone], t1's destroy admitted (removing), both ready, t1 removed" ||
  fail "reconcile rc=$rc list=$lst marks=$(cat "$T/mark.log") :: $out"
lst=$(yq -r '.env.steps."052-gcs-workspace-docs".workspaces | join(",")' "$CNF")
[[ "$lst" == "m2proof1,p1gone" ]] && pass "reconcile: the 052 docs buckets follow (+m2proof1 +p1gone -t1)" || fail "reconcile docs list: $lst"

# --- 5e. spec 158 10.5 (H3): one stuck row holds up no other ------------------
# zq-wait is a new hidden slug with no placeholder (no overlay line), newt a
# visible add (TENANT_VISIBLE=0 for both; e2e-newt stays visible by its name)
printf 'workspaces:\n  ws-hidden-01: zq-old\n' >"$T/ovl-w.yaml"
wait_rec() { in_orc TENANT_VISIBLE=0 SPL_PRIVATE_CNF="$T/ovl-w.yaml" "$@"; }
grep -q 'requested_at' <<<"$rows_sql" && pass "5e. the open-rows read carries each row's age (requested_at)" || fail "5e. open-rows SQL lacks requested_at: $rows_sql"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec STUB_ROWS=$'row zq-wait pending active on 120\nrow e2e-newt pending active on 120' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q '^open=2$' <<<"$out" && grep -q '^apply=1$' <<<"$out" &&
  grep -q 'add \[e2e-newt\] remove \[\] wait \[zq-wait\]' <<<"$out" &&
  pass "5e. DRY_RUN: the hidden row with no placeholder waits, outside apply; the visible add is the apply" || fail "5e. dry rc=$rc: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec DRY_RUN=0 STUB_ROWS=$'row zq-wait pending active on 120\nrow e2e-newt pending active on 120' STUB_PLAN_019="$P_ADD" STUB_PLAN_025="$P_ADD" 2>&1); rc=$?
lst=$(yq -r '.env.dns.mapped_tenants | join(",")' "$CNF")
[[ $rc == 0 && "$lst" == "t1,e2e-newt" ]] && grep -q 'do-provision 019' "$STUB_LOG" &&
  [[ "$(grep MARK "$T/mark.log" | sort)" == $'MARK e2e-newt ready\nMARK zq-wait pending' ]] &&
  ! grep -q zq-wait "$CNF" "$T/ovl-w.yaml" && grep -q 'wait \[zq-wait\]' <<<"$(grep '^OK' <<<"$out")" &&
  pass "5e. a hidden row with no placeholder + a visible add: the add goes (ready), the row stays pending, the run is green" ||
  fail "5e. wait + add rc=$rc list=$lst marks=[$(cat "$T/mark.log")] make=[$(cat "$STUB_LOG")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec DRY_RUN=0 REAL_MARK=1 STUB_ROWS=$'row zq-wait pending active on 120' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q 'tenant_hosts zq-wait pending -> pending (waits (2 of 30 min): no placeholder in the private overlay yet' <<<"$out" &&
  pass "5e. the waiting row's detail says what it waits for and for how long; no make" || fail "5e. wait detail rc=$rc make=[$(cat "$STUB_LOG")] :: $out"
# CONTROL: past HOST_WAIT_LIMIT the same row is failed with its reason, and the run is red
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec DRY_RUN=0 REAL_MARK=1 STUB_ROWS=$'row zq-wait pending active on 1860' 2>&1); rc=$?
[[ $rc != 0 && ! -s "$STUB_LOG" ]] && grep -q 'tenant_hosts zq-wait pending -> failed (waited 31 min, past HOST_WAIT_LIMIT=30 min: no placeholder' <<<"$out" &&
  grep -q 'FATAL 1 tenant host(s) not ready' <<<"$out" && ! grep -q zq-wait "$CNF" &&
  pass "5e. CONTROL: past HOST_WAIT_LIMIT (31 > 30 min) -> failed with its reason, the run is red" || fail "5e. limit rc=$rc :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec DRY_RUN=0 HOST_WAIT_LIMIT=60 STUB_ROWS=$'row zq-wait failed active on 1860\nrow e2e-newt pending active on 1860' STUB_PLAN_019="$P_ADD" STUB_PLAN_025="$P_ADD" 2>&1); rc=$?
[[ $rc == 0 ]] && [[ "$(grep MARK "$T/mark.log" | sort)" == $'MARK e2e-newt ready\nMARK zq-wait pending' ]] &&
  pass "5e. HOST_WAIT_LIMIT=60: a 31 min wait is still pending, the add still goes" || fail "5e. limit 60 rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec DRY_RUN=0 STUB_ROWS=$'row zq-wait failed active on 1860\nrow e2e-newt pending active on 1860' STUB_PLAN_019="$P_ADD" STUB_PLAN_025="$P_ADD" 2>&1); rc=$?
[[ $rc != 0 ]] && [[ "$(grep MARK "$T/mark.log" | sort)" == $'MARK e2e-newt ready\nMARK zq-wait failed' ]] &&
  pass "5e. past the limit the add of the same run still goes; only the stuck row fails" || fail "5e. limit + add rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec DRY_RUN=0 CHECK_ONLY=1 STUB_ROWS=$'row zq-wait pending active on 1860' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$T/mark.log" ]] && grep -q 'wait \[zq-wait\]' <<<"$out" &&
  pass "5e. CHECK_ONLY lists a waiting row and records nothing" || fail "5e. CHECK_ONLY rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec DRY_RUN=0 HOST_WAIT_LIMIT=x STUB_ROWS=$'row zq-wait pending active on 1' 2>&1); rc=$?
[[ $rc != 0 ]] && grep -q 'FATAL HOST_WAIT_LIMIT must be whole minutes' <<<"$out" &&
  pass "5e. CONTROL: a HOST_WAIT_LIMIT that is not whole minutes is refused" || fail "5e. bad limit rc=$rc :: $out"
rm -f "$T/tenant-host.lock"

# --- 5e2. SPL-8460: a slug the public cnf names, not mapped: pending provision --
# zq-named stands under a tenant key of all.env.yaml (public), is neither
# mapped nor a 052 bucket, and has no placeholder: the reserve never makes one
ALLF="$FAKE/csi-spl-cnf/csi-spl/all.env.yaml"; cp "$ALLF" "$T/all.5e2"
printf '  docs:\n    repo_export_tenants: [zq-named]\n' >>"$ALLF"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec STUB_ROWS=$'row zq-named pending active on 1860' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q 'wait \[\] pending-provision \[zq-named\]' <<<"$out" && grep -q '^apply=0$' <<<"$out" &&
  pass "5e2. DRY_RUN: a cnf-named, unmapped row is pending provision, outside apply" || fail "5e2. dry rc=$rc :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec DRY_RUN=0 REAL_MARK=1 STUB_ROWS=$'row zq-named failed active on 1860' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q 'tenant_hosts zq-named .* -> pending (pending provision: the public cnf names it' <<<"$out" &&
  grep -q 'TENANT_ID=zq-named TENANT_VISIBLE=1 DRY_RUN=0' <<<"$out" && ! grep -q -- '-> failed' <<<"$out" && ! grep -q FATAL <<<"$out" &&
  ! grep -q zq-named "$CNF" && grep -q '^OK .*pending-provision \[zq-named\]' <<<"$out" &&
  pass "5e2. past HOST_WAIT_LIMIT (31 > 30 min) a cnf-named row stays pending with the provision command, the run is green, no make" ||
  fail "5e2. limit rc=$rc make=[$(cat "$STUB_LOG")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' wait_rec DRY_RUN=0 REAL_MARK=1 STUB_ROWS=$'row zq-named pending active on 1860\nrow zq-wait pending active on 1860' 2>&1); rc=$?
[[ $rc != 0 ]] && grep -q 'tenant_hosts zq-wait pending -> failed (waited 31 min' <<<"$out" && grep -q 'tenant_hosts zq-named .* -> pending (pending provision' <<<"$out" &&
  pass "5e2. CONTROL: an unnamed hidden row of the same run still fails past the limit" || fail "5e2. control rc=$rc :: $out"
cp "$T/all.5e2" "$ALLF"; rm -f "$T/tenant-host.lock"

# --- 5f. spec 158 H5: a reserved placeholder is held HOST_RESERVE_HOLD minutes --
# zq-res has a line the master box's reserve wrote (`# reserved <ts>`), so the
# other boxes' pull cron has it before the cnf names ws-hidden-02
res_ovl() { printf 'workspaces:\n  ws-hidden-01: zq-old\n  ws-hidden-02: zq-res%s\n' "$1" >"$T/ovl-r.yaml"; }
res_ago() { res_ovl "  # reserved $(date -u -d "-$1 min" +%Y-%m-%dT%H:%M:%SZ)"; }
res_rec() { in_orc TENANT_VISIBLE=0 SPL_PRIVATE_CNF="$T/ovl-r.yaml" "$@"; }
reset; res_ago 3
out=$(SNIPPET='do_spl_tenant_host_reconcile' res_rec STUB_ROWS=$'row zq-res pending active on 200' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q 'add \[\] remove \[\] wait \[zq-res\]' <<<"$out" && grep -q '^apply=0$' <<<"$out" &&
  pass "5f. a placeholder reserved 3 min ago (default hold 5) waits, outside apply" || fail "5f. 3 min rc=$rc :: $out"
reset; res_ago 6
out=$(SNIPPET='do_spl_tenant_host_reconcile' res_rec STUB_ROWS=$'row zq-res pending active on 400' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'add \[zq-res\] remove \[\] wait \[\]' <<<"$out" && grep -q '^apply=1$' <<<"$out" &&
  pass "5f. one reserved 6 min ago is an add" || fail "5f. 6 min rc=$rc :: $out"
reset; res_ago 5
out=$(SNIPPET='do_spl_tenant_host_reconcile' res_rec HOST_RESERVE_HOLD=10 STUB_ROWS=$'row zq-res pending active on 300' 2>&1); rc=$?
grep -q 'wait \[zq-res\]' <<<"$out" && pass "5f. HOST_RESERVE_HOLD=10: a 5-minute-old reservation waits" || fail "5f. hold 10, 5 min :: $out"
reset; res_ago 11
out=$(SNIPPET='do_spl_tenant_host_reconcile' res_rec HOST_RESERVE_HOLD=10 STUB_ROWS=$'row zq-res pending active on 660' 2>&1); rc=$?
grep -q 'add \[zq-res\]' <<<"$out" && pass "5f. HOST_RESERVE_HOLD=10: an 11-minute-old one is an add" || fail "5f. hold 10, 11 min :: $out"
# CONTROL: the same line with no reservation stamp (added by hand) is never held
reset; res_ovl ""
out=$(SNIPPET='do_spl_tenant_host_reconcile' res_rec STUB_ROWS=$'row zq-res pending active on 60' 2>&1); rc=$?
grep -q 'add \[zq-res\] remove \[\] wait \[\]' <<<"$out" && pass "5f. CONTROL: a hand-added line (no stamp) is an add at once" || fail "5f. no stamp :: $out"
# the held row's detail names the placeholder and the hold, never the slug; no make
reset; res_ago 2
out=$(SNIPPET='do_spl_tenant_host_reconcile' res_rec DRY_RUN=0 REAL_MARK=1 STUB_ROWS=$'row zq-res pending active on 130' 2>&1); rc=$?
det=$(grep -o 'pending -> pending (.*' <<<"$out")
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q 'ws-hidden-02 reserved .*, held 5 min so every box has pulled it (2 of 5 min)' <<<"$det" && ! grep -q zq-res <<<"$det" &&
  ! grep -q ws-hidden-02 "$CNF" && pass "5f. DRY_RUN=0: the held row stays pending, its detail names the placeholder and the hold, not the slug; no make, no cnf edit" ||
  fail "5f. held detail rc=$rc make=[$(cat "$STUB_LOG")] :: $out"
reset; res_ovl "  # reserved not-a-time"
out=$(SNIPPET='do_spl_tenant_host_reconcile' res_rec STUB_ROWS=$'row zq-res pending active on 60' 2>&1)
grep -q 'wait \[zq-res\]' <<<"$out" && pass "5f. an unreadable stamp reads as held (HOST_WAIT_LIMIT still ends it)" || fail "5f. bad stamp :: $out"
rm -f "$T/tenant-host.lock"

# --- 5d. SPL-1811: a deleted tenant is never added; a failed push keeps removing --
grep -q "WHEN t.tenant_id IS NULL THEN 'gone'" <<<"$rows_sql" && grep -q 'BEGIN TRANSACTION READ ONLY' <<<"$rows_sql" && ! grep -qE '^(INSERT|UPDATE|DELETE|COMMIT)' <<<"$rows_sql" &&
  pass "reconcile: the open-rows read marks a row with no tenants row 'gone', still read only" || fail "open-rows SQL: $rows_sql"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc STUB_ROWS=$'row seedgone failed - gone\nrow newt pending active on' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'add \[newt\] remove \[seedgone\]' <<<"$out" && grep -q 'WARN seedgone is failed but has no tenants row' <<<"$out" &&
  pass "reconcile CONTROL: a failed row of a deleted tenant (seed-search) is a remove, never an add" || fail "deleted tenant rc=$rc: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_ROWS=$'row seedgone failed - gone' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -qx 'MARK seedgone removed' "$T/mark.log" && ! grep -q 'MARK seedgone ready' "$T/mark.log" && ! grep -q seedgone "$CNF" &&
  ! grep -q 'seedgone' "$STUB_TFV" && pass "reconcile: the deleted tenant gets no host and no docs bucket; its row ends removed" || fail "deleted tenant applied rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_PUSH_RC=1 STUB_ROWS=$'row newt pending active on\nrow t1 removing - gone' 2>&1); rc=$?
[[ $rc != 0 ]] && grep -qx 'MARK newt failed' "$T/mark.log" && grep -qx 'MARK t1 removing' "$T/mark.log" && ! grep -q 'MARK t1 failed' "$T/mark.log" &&
  ! grep -q do-provision "$STUB_LOG" && pass "reconcile CONTROL: a failed cnf push -> the add failed, the removing row stays removing, no apply" ||
  fail "failed push rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_ROWS=$'row t1 removing - gone' STUB_PLAN_019="${P_DEL//t1.dev/other.dev}" 2>&1); rc=$?
[[ $rc != 0 ]] && grep -qx 'MARK t1 removing' "$T/mark.log" && ! grep -q 'MARK t1 failed' "$T/mark.log" && ! grep -q do-provision "$STUB_LOG" &&
  pass "reconcile CONTROL: a refused plan keeps the removing row removing" || fail "refused plan rc=$rc marks=[$(cat "$T/mark.log")] :: $out"

# --- 5a. reconcile: a mapped pending row is only checked (ws-c) -------
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_ROWS=$'row t1 pending manual' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && cmp -s "$ORIG" "$CNF" && grep -q '^open=1$' <<<"$out" && grep -q '^apply=0$' <<<"$out" &&
  [[ "$(grep -v NOTIFY "$T/mark.log")" == $'CERT t1.dev.example.test\nPROBE t1.dev.example.test\nMARK t1 ready' ]] &&
  pass "reconcile: a pending row already mapped -> apply=0, no make, no cnf, no push; domain + probe -> ready" ||
  fail "reconcile check-only rc=$rc make=[$(cat "$STUB_LOG")] marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_probe_wui_host() { return 1; }; do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_ROWS=$'row t1 pending manual' PROBE_TIMEOUT_SECONDS=0 PROBE_POLL_SECONDS=0 2>&1); rc=$?
[[ $rc != 0 ]] && grep -q 'MARK t1 failed' "$T/mark.log" && ! grep -q NOTIFY "$T/mark.log" &&
  pass "reconcile CONTROL: a mapped host whose probe fails -> failed, non-zero, no notice" || fail "reconcile probe fail rc=$rc marks=[$(cat "$T/mark.log")]"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 CHECK_ONLY=1 STUB_ROWS=$'row t1 pending manual\nrow newt pending manual' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && cmp -s "$ORIG" "$CNF" && grep -q '^apply=0$' <<<"$out" && grep -q 'MARK t1 ready' "$T/mark.log" &&
  ! grep -q 'newt' "$T/mark.log" && grep -q 'add \[newt\]' <<<"$out" &&
  pass "reconcile CHECK_ONLY: the unmapped newt is listed, never applied; t1 checked -> ready" || fail "CHECK_ONLY rc=$rc make=[$(cat "$STUB_LOG")] :: $out"

# --- 5a2. a mapped row whose apply never finished (SPL-5008) ---------------------
P_ONE='Plan: 1 to add, 0 to change, 0 to destroy.'
# the state wf 40 run 42379025089 waited an hour on: mapped, no custom domain
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc STUB_DOMAIN_STATE=absent STUB_ROWS=$'row t1 failed manual on' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" && ! -s "$T/mark.log" ]] && grep -q '^open=1$' <<<"$out" && grep -q '^apply=1$' <<<"$out" && grep -q 'add \[t1\]' <<<"$out" &&
  pass "SPL-5008 DRY_RUN: mapped, custom domain absent -> apply=1 (the job builds the tf stack), nothing touched" || fail "absent dry rc=$rc make=[$(cat "$STUB_LOG")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_DOMAIN_STATE=absent STUB_PLAN_052="$P_ONE" STUB_ROWS=$'row t1 failed manual on' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'do-provision 052' "$STUB_LOG" && cmp -s "$ORIG" "$CNF" &&
  [[ "$(grep -v -e NOTIFY -e PUSH "$T/mark.log")" == $'CERT t1.dev.example.test\nPROBE t1.dev.example.test\nMARK t1 ready' ]] &&
  pass "SPL-5008: the row goes through plan + provision with the cnf unchanged, then cert + probe -> ready" || fail "absent apply rc=$rc make=[$(cat "$STUB_LOG")] marks=[$(cat "$T/mark.log")] :: $out"
# a mapped PUBLIC slug in CI: an edit through the "new tenant" path would refuse it as a new hidden workspace
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 TENANT_VISIBLE=0 GITHUB_ACTIONS=true STUB_DOMAIN_STATE=absent STUB_PLAN_052="$P_ONE" STUB_ROWS=$'row t1 failed manual on' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'do-provision 052' "$STUB_LOG" && cmp -s "$ORIG" "$CNF" && grep -q 'MARK t1 ready' "$T/mark.log" &&
  pass "SPL-5008: a mapped public slug is not re-added: never read as a new hidden workspace" || fail "public slug rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
# died between 019 and 025: the domain exists, its records do not
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc STUB_DOMAIN_STATE='HOST_UNHOSTED OWNERSHIP_MISSING CERT_PENDING' STUB_ROWS=$'row t1 pending manual on' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q '^apply=1$' <<<"$out" && pass "SPL-5008: a run that died before 025 (host and ownership not active) goes back to the apply" || fail "partial rc=$rc :: $out"
# refused, then retried: the failed row is still an apply, run after run
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_DOMAIN_STATE=absent STUB_PLAN_052='Error: refused' STUB_ROWS=$'row t1 pending manual on' 2>&1); rc=$?
[[ $rc != 0 ]] && grep -q 'MARK t1 failed' "$T/mark.log" && ! grep -q do-provision "$STUB_LOG" && ! grep -q CERT "$T/mark.log" &&
  pass "SPL-5008: a refused apply marks it failed, with no cert wait" || fail "refused rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 STUB_DOMAIN_STATE=absent STUB_PLAN_052="$P_ONE" STUB_ROWS=$'row t1 failed manual on' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'do-provision 052' "$STUB_LOG" && grep -q 'MARK t1 ready' "$T/mark.log" &&
  pass "SPL-5008: the next run completes the failed row" || fail "retry rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
# CHECK_ONLY never applies and never waits on a domain that is not there
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 CHECK_ONLY=1 STUB_DOMAIN_STATE=absent STUB_ROWS=$'row t1 failed manual on' 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" && ! -s "$T/mark.log" ]] && grep -q '^apply=0$' <<<"$out" && grep -q 'add \[t1\] .*left for a full run' <<<"$out" &&
  pass "SPL-5008 CHECK_ONLY: an absent domain is said at once, no cert wait, no apply" || fail "absent check-only rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
# CONTROLS: c7b6e8db's reason stands: a live or unreadable domain gets no terraform
for st in 'HOST_ACTIVE OWNERSHIP_ACTIVE CERT_ACTIVE' 'HOST_ACTIVE OWNERSHIP_ACTIVE CERT_PENDING' unknown ''; do
  reset
  out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc STUB_DOMAIN_STATE="${st:-garbage line}" STUB_ROWS=$'row t1 pending manual on' 2>&1); rc=$?
  [[ $rc == 0 ]] && grep -q '^apply=0$' <<<"$out" && pass "CONTROL c7b6e8db: mapped, domain '${st:-garbage}' -> check only, apply=0" || fail "control '$st' rc=$rc :: $out"
done
# the apex has no custom domain: its row is never read as absent
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc STUB_DOMAIN_STATE=absent STUB_ROWS=$'row apex0 pending manual on' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q '^apply=0$' <<<"$out" && pass "the apex tenant stays check-only" || fail "apex rc=$rc :: $out"

# the real one-shot read: one GET (curl stubbed at the network), one DOMAIN_STATE line
mkdir -p "$T/read-bin"; echo '{}' >"$T/sa.json"
printf '#!/usr/bin/env bash\necho "$*" >>"$CURL_LOG"\nprintf "%%s" "$STUB_CURL"\n' >"$T/read-bin/curl"
printf '#!/usr/bin/env bash\necho tok\n' >"$T/read-bin/gcloud"
chmod +x "$T/read-bin/curl" "$T/read-bin/gcloud"
read_once() {
  : >"$T/curl.log"
  SNIPPET='source "$WAIT_SRC"; spl_require_cloud_env() { :; }; do_gcp_isolated_active_account() { echo sa@example.test; }; do_gcp_log_identity() { :; }
    DOMAIN=t1.dev.example.test DOMAIN_READ_ONCE=1 do_spl_wait_for_firebase_domain' \
    in_orc PATH="$T/read-bin:$T/bin:$PATH" WAIT_SRC="$PROJ_ROOT/src/bash/run/spl-wait-for-firebase-domain.func.sh" CURL_LOG="$T/curl.log" SPL_PROJECT=csi-spl-dev SPL_SA_KEY="$T/sa.json" TIMEOUT_SECONDS=0 POLL_SECONDS=0 STUB_CURL="$1" 2>&1 | sed -n 's/^DOMAIN_STATE //p'
}
for c in '{"error":{"code":404,"status":"NOT_FOUND"}}|absent' '{"error":{"code":403,"status":"PERMISSION_DENIED"}}|unknown' '|unknown' \
  '{"hostState":"HOST_UNHOSTED","ownershipState":"OWNERSHIP_MISSING"}|HOST_UNHOSTED OWNERSHIP_MISSING absent' \
  '{"hostState":"HOST_ACTIVE","ownershipState":"OWNERSHIP_ACTIVE","cert":{"state":"CERT_ACTIVE"}}|HOST_ACTIVE OWNERSHIP_ACTIVE CERT_ACTIVE'; do
  got="$(read_once "${c%|*}")"
  [[ "$got" == "${c##*|}" && "$(wc -l <"$T/curl.log")" == 1 ]] && pass "the read of '${c%|*}' -> '${c##*|}', one GET" || fail "read '${c%|*}': got '$got', $(wc -l <"$T/curl.log") GETs"
done

# --- 5b. every WUI entry point is mapped ------------------------------------------
# opt-in (I6, SPL-3463): a live cnf check turns a cnf edit into an orc
# test red; the reconcile runs the same check on the live cnf before any apply
LIVE_ENVS="${LIVE_ENVS:-}"
for e in $LIVE_ENVS; do
  out=$(SNIPPET='spl_th_entry_check "$C"' in_orc ENV=$e C="$APP_ROOT/csi-spl-cnf/csi-spl/$e.env.yaml" 2>&1) &&
    pass "live $e cnf: every WUI entry point (052 workspaces, enabled demo) is in env.dns.mapped_tenants" || fail "live $e cnf: $out"
done
reset; sed -i '/^  demo:$/,/^    enabled:/ s/^    enabled: .*/    enabled: true/' "$CNF"
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc STUB_ROWS="" 2>&1); rc=$?
[[ $rc != 0 ]] && grep -q 'FATAL WUI entry point(s) not in env.dns.mapped_tenants.*: demo ' <<<"$out" &&
  pass "CONTROL: an enabled demo not in mapped_tenants fails the reconcile, naming demo" || fail "unmapped demo not caught rc=$rc: $out"
sed -i 's/^    mapped_tenants: \[t1\]$/    mapped_tenants: [t1, demo]/' "$CNF"
SNIPPET='spl_th_entry_check "$C"' in_orc C="$CNF" >/dev/null 2>&1 && pass "CONTROL: once demo is mapped the check passes" || fail "mapped demo still refused"

# --- 5c. the ready notice -----------------------------------------------------------
reset
SNIPPET='do_spl_cloud_cnf; spl_th_finish t1' in_orc STUB_PREV=ready >/dev/null 2>&1
grep -q 'MARK t1 ready' "$T/mark.log" && ! grep -q NOTIFY "$T/mark.log" && pass "notice: a host that was ready already is not announced again" ||
  fail "re-announced: $(cat "$T/mark.log")"
reset
SNIPPET='do_spl_cloud_cnf; spl_th_finish t1' in_orc STUB_PREV=none TH_NOTIFY=0 >/dev/null 2>&1
grep -q 'MARK t1 ready' "$T/mark.log" && ! grep -q NOTIFY "$T/mark.log" && pass "notice: TH_NOTIFY=0 posts nothing" || fail "TH_NOTIFY=0: $(cat "$T/mark.log")"
reset
out=$(SNIPPET='do_spl_cloud_cnf; spl_th_finish t1' in_orc STUB_PREV=pending SPL_TH_NOTIFY_FN=false 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'WARN t1.dev.example.test ready, the notice was NOT posted' <<<"$out" &&
  pass "notice: a refused post is a WARN with the command, the host stays ready (rc 0)" || fail "refused notice rc=$rc: $out"

reset
SNIPPET='do_spl_cloud_cnf; spl_th_finish t1' in_orc STUB_PREV=pending STUB_OWNERS=$'owner HUM-36\nowner HUM-5\n' >/dev/null 2>&1
grep -q 'NOTIFY .* Owner: HUM-36 HUM-5, cc HUM-10$' "$T/mark.log" && pass "notice: every owner the lookup returns is named" || fail "owners: $(cat "$T/mark.log")"
reset
SNIPPET='do_spl_cloud_cnf; spl_th_finish t1' in_orc STUB_PREV=pending STUB_OWNERS="" >/dev/null 2>&1
grep -q 'NOTIFY .* Owner: none (no biz_owner or admin member), cc HUM-10$' "$T/mark.log" && pass "notice: a workspace with neither biz_owner nor admin says so (not a bare unknown)" || fail "no owner: $(cat "$T/mark.log")"
: >"$T/notify-env.log"
SNIPPET='do_spl_cloud_cnf; export SPL_STATE_DIR SPL_CNF; GCP_ACCOUNT=dev-sa@example.test; export GCP_ACCOUNT; spl_th_finish t1' in_orc STUB_PREV=pending >/dev/null 2>&1
[[ "$(cat "$T/notify-env.log")" == "NOTIFY-ENV state= cnf= acct=" ]] &&
  pass "notice: the lease-env post gets no SPL_* / account of the host env (a dev run posts into prd t1)" || fail "notify env leaked: $(cat "$T/notify-env.log")"
# the lookup: the biz_owner members (047 W1, the buyer), else the admins - never a role name that does not exist
sql=$(sed -n '/^_spl_th_owners_sql()/,/^}/p' "$PROJ_ROOT/src/bash/run/spl-tenant-host-provision.func.sh")
grep -q "THEN 'biz_owner' ELSE 'admin' END" <<<"$sql" && ! grep -q "role = 'owner'" <<<"$sql" &&
  pass "owner lookup: biz_owner, else admin (live prd n=2: ws-c -> HUM-36, ws-d -> its 3 admins)" || fail "owner lookup SQL: $sql"

# --- 6. cnf push from a throwaway worktree onto a local bare trunk --------------------
G="$T/git"; mkdir -p "$G"
git init -q --bare -b master "$G/origin.git"
git clone -q "$G/origin.git" "$G/wc" 2>/dev/null
mkdir -p "$G/wc/csi-spl-cnf/csi-spl/dev/tf"
cp "$ORIG" "$G/wc/csi-spl-cnf/csi-spl/dev.env.yaml"; echo '{}' >"$G/wc/csi-spl-cnf/csi-spl/dev.env.json"
cp "$FAKE"/csi-spl-cnf/csi-spl/dev/tf/* "$G/wc/csi-spl-cnf/csi-spl/dev/tf/"
echo untouched >"$G/wc/other.txt"
git -C "$G/wc" add -A && git -C "$G/wc" -c user.name="FirstName LastName" -c user.email=owner@example.test commit -qm seed && git -C "$G/wc" push -q origin master
# the trunk moves on (another lane) while this tree is behind it
git clone -q "$G/origin.git" "$G/peer" 2>/dev/null
echo peer >"$G/peer/peer.txt"; git -C "$G/peer" add peer.txt
git -C "$G/peer" -c user.name=Peer -c user.email=peer@example.test commit -qm peer && git -C "$G/peer" push -q origin master
echo dirty >>"$G/wc/other.txt"
sed -e 's/mapped_tenants: \[t1\]/mapped_tenants: [t1, newt]/' -e 's/^      workspaces: \[t1\]$/      workspaces: [t1, newt]/' "$ORIG" >"$G/wc/csi-spl-cnf/csi-spl/dev.env.yaml"
cp "$G/wc/csi-spl-cnf/csi-spl/dev.env.yaml" "$T/edited.yaml"
push() { SNIPPET='do_spl_cloud_cnf; spl_th_cnf_push "cnf(024): dev tenant hosts +newt"' in_orc REAL_PUSH=1 SPL_TH_PUSH_BACKOFF=0 APP_PATH="$G/wc" 2>&1; }
wc_head=$(git -C "$G/wc" rev-parse HEAD)
# SPL-8365: a live worktree under a folder this user cannot see
mkdir "$G/fence"; git -C "$G/wc" worktree add -q --detach "$G/fence/live" HEAD; chmod 000 "$G/fence"
out=$(push); rc=$?
chmod 700 "$G/fence"
git -C "$G/fence/live" rev-parse HEAD >/dev/null 2>&1 && pass "a live worktree behind a closed folder keeps its entry" || fail "the cnf push dropped the fenced worktree's entry"
git -C "$G/wc" worktree remove --force "$G/fence/live" 2>/dev/null
head_ae=$(git -C "$G/origin.git" log -1 --no-mailmap --format='%an|%ae|%ce')
files=$(git -C "$G/origin.git" show --name-only --format= master)
body=$(git -C "$G/origin.git" log -1 --format=%B master)
[[ $rc == 0 && "$head_ae" == "FirstName LastName|owner@example.test|owner@example.test" ]] &&
  git -C "$G/origin.git" cat-file -e master:peer.txt &&
  pass "cnf push landed on the moved trunk as the history's cnf author, the peer's commit kept" || fail "cnf push rc=$rc id=$head_ae :: $out"
[[ $(git -C "$G/origin.git" show master:csi-spl-cnf/csi-spl/dev.env.yaml | yq -r '.env.steps."052-gcs-workspace-docs".workspaces | join(",")') == "t1,newt" ]] &&
  pass "cnf push replays the 052 docs workspaces edit onto the trunk" || fail "pushed docs list: $(git -C "$G/origin.git" show master:csi-spl-cnf/csi-spl/dev.env.yaml | grep -n 'workspaces:')"
[[ "$files" == "csi-spl-cnf/csi-spl/dev.env.yaml" ]] && pass "cnf push commits only the env's cnf paths (the dirty other.txt is not in it)" || fail "pushed files: $files"
grep -qiE '^(Co-Authored-By|Claude-Session|Generated with)' <<<"$body" && fail "AI trailer in the cnf commit" || pass "no AI trailer in the cnf commit"
[[ "$(head -1 <<<"$body")" == "cnf(024): dev tenant hosts +newt" ]] && pass "the cnf commit's subject is the caller's message (do_log's global msg does not leak in)" || fail "commit message: $body"
# 6b. SPL-6500: the pushed cnf commit carries its release note; the verdict is
# the one CI's release-note job reads (_rn_commit), on the scratch trunk
rn=$(bash -c 'source "$1"; _rn_commit "$2" master' _ "$PROJ_ROOT/../csi-spl-iac/src/bash/run/check-release-note.func.sh" "$G/origin.git")
[[ "$rn" == full ]] && pass "6b. the cnf commit passes the CI release-note check (six trailers, kind full)" || fail "6b. release-note verdict: [$rn] :: $body"
grep -q 'newt' <<<"$(git -C "$G/origin.git" log -1 --format=%b master)" && fail "6b. the release note names the tenant slug" || pass "6b. the release note names no tenant slug (the row is public)"
grep -q 'OK cnf pushed: [0-9a-f]\{9\} cnf(024): dev tenant hosts +newt$' <<<"$out" && pass "6b. the OK cnf pushed log line is one line, the subject only" || fail "6b. pushed line: $(grep 'cnf pushed' <<<"$out")"
[[ $(git -C "$G/wc" worktree list | wc -l) == 1 ]] && pass "the throwaway worktree is gone" || fail "worktree left: $(git -C "$G/wc" worktree list)"
grep -q "throwaway worktree $G/\.wc-cnf-push\.[A-Za-z0-9]*/wt" <<<"$out" && ! compgen -G "$G/.wc-cnf-push.*" >/dev/null &&
  pass "the throwaway worktree sat beside the checkout (its filesystem, not /tmp: pnpm store EACCES) and is removed" || fail "throwaway dir: $(ls -a "$G") :: $out"
[[ "$(git -C "$G/wc" rev-parse HEAD)" == "$wc_head" ]] && cmp -s "$T/edited.yaml" "$G/wc/csi-spl-cnf/csi-spl/dev.env.yaml" &&
  pass "the tree that kept the edit: never committed in (HEAD unchanged), same content (other.txt dirty: no fast-forward)" || fail "tree after push: $(git -C "$G/wc" log -1 --oneline) $(git -C "$G/wc" status --short)"
# with no other change the tree is brought onto the trunk: clean, HEAD = trunk
git -C "$G/wc" checkout -q -- other.txt
sed -i 's/mapped_tenants: \[t1, newt\]/mapped_tenants: [t1, newt, two]/' "$G/wc/csi-spl-cnf/csi-spl/dev.env.yaml"
out=$(push); rc=$?
[[ $rc == 0 && "$(git -C "$G/wc" rev-parse HEAD)" == "$(git -C "$G/origin.git" rev-parse master)" && -z "$(git -C "$G/wc" status --porcelain -uno)" ]] &&
  grep -q 'two\]' "$G/wc/csi-spl-cnf/csi-spl/dev.env.yaml" &&
  pass "a clean tree on master ends fast-forwarded onto the trunk: no leftover edit, no local commit" || fail "tree not on trunk rc=$rc: $(git -C "$G/wc" status --short) :: $out"
# a rejected push FAILS loudly; nothing lands
sed -i 's/, two\]/, two, rej]/' "$G/wc/csi-spl-cnf/csi-spl/dev.env.yaml"
printf '#!/bin/sh\necho "remote: refused by policy" >&2\nexit 1\n' >"$G/origin.git/hooks/pre-receive"; chmod +x "$G/origin.git/hooks/pre-receive"
before=$(git -C "$G/origin.git" rev-parse master)
out=$(push); rc=$?
[[ $rc != 0 && "$(git -C "$G/origin.git" rev-parse master)" == "$before" ]] && grep -q 'FATAL CNF push: the dev cnf commit did not land on master after 5 tries' <<<"$out" &&
  grep -q 'refused by policy' <<<"$out" && grep -q 'rej\]' "$G/wc/csi-spl-cnf/csi-spl/dev.env.yaml" && [[ "$(git -C "$G/wc" rev-parse HEAD)" == "$before" ]] &&
  pass "CONTROL: a rejected push fails non-zero with the remote's reason; the edit stays in the tree, nothing committed there" || fail "rejected push rc=$rc :: $out"
rm -f "$G/origin.git/hooks/pre-receive"
# an unpushed local commit of the cnf is refused, not built on
git -C "$G/wc" add csi-spl-cnf/csi-spl/dev.env.yaml && git -C "$G/wc" -c user.name=X -c user.email=x@example.test commit -qm 'local only'
out=$(push); rc=$?
[[ $rc != 0 ]] && grep -q 'local commit(s) of the dev cnf that origin/master lacks' <<<"$out" &&
  pass "CONTROL: an unpushed local cnf commit (the ws-d hour) is refused loudly" || fail "local commit rc=$rc :: $out"
# --- 6c. SPL-10047: <env>.env.json also renders from all.env.yaml. The trunk
# changed it (and re-rendered the json) after this tree's HEAD while the env
# yaml stayed equal: the push must keep the trunk's json lines, or the pre-push
# gate refuses it as a stale render (tpl-gen render dev)
git clone -q "$G/origin.git" "$G/wc2" 2>/dev/null; git -C "$G/peer" pull -q origin master
A=csi-spl-cnf/csi-spl; peer_push() { git -C "$G/peer" add "$A" && git -C "$G/peer" -c user.name="FirstName LastName" -c user.email=owner@example.test commit -qm "$1" && git -C "$G/peer" push -q origin master; }
echo 'a: 1' >"$G/peer/$A/all.env.yaml"; seq 20 | jq -s '{a: 1, pad: ., hosts: ["t1"]}' >"$G/peer/$A/dev.env.json"
peer_push "json base"; git -C "$G/wc2" pull -q origin master
echo 'a: 2' >"$G/peer/$A/all.env.yaml"; sed -i 's/"a": 1,/"a": 2,/' "$G/peer/$A/dev.env.json"; peer_push "all.env.yaml moved"
sed -i 's/^    mapped_tenants: \[\(.*\)\]$/    mapped_tenants: [\1, allm]/' "$G/wc2/$A/dev.env.yaml"
sed -i 's/"t1"/"t1",\n    "allm"/' "$G/wc2/$A/dev.env.json"
out=$(SNIPPET='do_spl_cloud_cnf; spl_th_cnf_push "cnf(024): dev tenant hosts +allm"' in_orc REAL_PUSH=1 SPL_TH_PUSH_BACKOFF=0 APP_PATH="$G/wc2" 2>&1); rc=$?
got=$(git -C "$G/origin.git" show "master:$A/dev.env.json" | jq -c '[.a, .hosts]')
[[ $rc == 0 && "$got" == '[2,["t1","allm"]]' ]] && pass "6c. all.env.yaml moved on the trunk: the pushed json holds the trunk's value and the new host" || fail "6c. rc=$rc json=$got :: $out"
# --- 6a. SPL-1811: the push runs as the caller's AGENT_ID, never as $USER ---------
git -C "$G/wc" reset -q --hard origin/master
sed -i 's/^    mapped_tenants: \[\(.*\)\]$/    mapped_tenants: [\1, hk]/' "$G/wc/csi-spl-cnf/csi-spl/dev.env.yaml"
HOOK="$(git -C "$G/wc" rev-parse --path-format=absolute --git-path hooks/pre-push)"
printf '#!/bin/sh\necho "AGENT_ID=${AGENT_ID:-none}" >>"%s"\nexit 0\n' "$T/hook.log" >"$HOOK"; chmod +x "$HOOK"; : >"$T/hook.log"
before=$(git -C "$G/origin.git" rev-parse master)
out=$(SNIPPET='do_spl_cloud_cnf; spl_th_cnf_push "cnf(024): dev tenant hosts +hk"' in_orc REAL_PUSH=1 SPL_TH_PUSH_BACKOFF=0 APP_PATH="$G/wc" AGENT_ID= SPOOL_AGENT_ID= 2>&1); rc=$?
[[ $rc != 0 && "$(git -C "$G/origin.git" rev-parse master)" == "$before" && ! -s "$T/hook.log" ]] && grep -q 'FATAL CNF push: no AGENT_ID' <<<"$out" &&
  ! compgen -G "$G/.wc-cnf-push.*" >/dev/null &&
  pass "CONTROL: a pre-push hook and no AGENT_ID -> FATAL before any worktree or push (never an ack as \$USER)" || fail "no AGENT_ID rc=$rc hook=[$(cat "$T/hook.log")] :: $out"
out=$(SNIPPET='do_spl_cloud_cnf; unset AGENT_ID; AGENT_ID=c-test; spl_th_cnf_push "cnf(024): dev tenant hosts +hk"' in_orc REAL_PUSH=1 SPL_TH_PUSH_BACKOFF=0 APP_PATH="$G/wc" SPOOL_AGENT_ID= 2>&1); rc=$?
[[ $rc == 0 && "$(cat "$T/hook.log")" == "AGENT_ID=c-test" ]] && grep -q 'hk\]' <<<"$(git -C "$G/origin.git" show master:csi-spl-cnf/csi-spl/dev.env.yaml)" &&
  pass "the cnf push hands the caller's AGENT_ID (even unexported) to the pre-push hook, and lands" || fail "AGENT_ID pass-through rc=$rc hook=[$(cat "$T/hook.log")] :: $out"
rm -f "$HOOK"
# --- 6c. SPL-8978: a removal names the commit it undoes ------------------------------
U="$T/undo"; UC="$U/wc/csi-spl-cnf/csi-spl"; mkdir -p "$U"
git init -q --bare -b master "$U/origin.git"; git clone -q "$U/origin.git" "$U/wc" 2>/dev/null; mkdir -p "$UC/dev/tf"; echo zone >"$UC/dev/tf/025-gcp-dns-zone.vars.tfvars"
uset() { # <hosts, comma separated>: the env yaml and its rendered twins list them
  sed -e "s/^    mapped_tenants: .*/    mapped_tenants: [$1]/" -e "/052-gcs/,/053-gcs/s/^      workspaces: .*/      workspaces: [$1]/" "$ORIG" >"$UC/dev.env.yaml"
  echo "{\"hosts\": \"$1\"}" >"$UC/dev.env.json"
  for f in 019-firebase-static-site 052-gcs-workspace-docs; do echo "hosts = \"$1\"" >"$UC/dev/tf/$f.vars.tfvars"; done
}
ucommit() { # <hosts> <subject> -> the landed sha
  uset "$1"; git -C "$U/wc" add csi-spl-cnf
  git -C "$U/wc" -c user.name="FirstName LastName" -c user.email=owner@example.test commit -qm "$2" && git -C "$U/wc" push -q origin master && git -C "$U/wc" rev-parse HEAD
}
upush() { # <hosts> [VAR=value]...: the real push of that edit; sets out, rc, undo
  uset "$1"; shift
  out=$(SNIPPET='do_spl_cloud_cnf; spl_th_cnf_publish 024 "dev tenant hosts edit"' in_orc REAL_PUSH=1 SPL_TH_PUSH_BACKOFF=0 APP_PATH="$U/wc" "$@" 2>&1); rc=$?
  undo=$(git -C "$U/origin.git" log -1 --format=%B master | grep '^Undoes:' | paste -sd,)
}
stale() { # the real gate part on the last commit of <repo>
  bash -c 'do_log() { echo "$*"; }; source "$1"; STALE_TREE_TREE="$2" STALE_TREE_RANGE=HEAD~1..HEAD do_check_pre_push_stale_tree' _ "$PROJ_ROOT/../csi-spl-iac/src/bash/run/check-pre-push-stale-tree.func.sh" "$1" 2>&1
}
ucommit t1 seed >/dev/null
c1=$(ucommit "t1, gone" "an add whose subject names no host")
upush t1
[[ $rc == 0 && "$undo" == "Undoes: $c1" ]] && pass "6c. a removal's body names the commit that added the host" || fail "6c. rc=$rc undo=[$undo] want $c1 :: $out"
rn=$(bash -c 'source "$1"; _rn_commit "$2" master' _ "$PROJ_ROOT/../csi-spl-iac/src/bash/run/check-release-note.func.sh" "$U/origin.git")
[[ "$rn" == full ]] && pass "6c. the release note stays the last paragraph" || fail "6c. release-note verdict: [$rn]"
g_out=$(stale "$U/origin.git"); rc=$?
[[ $rc == 0 && -n "$undo" ]] && pass "6c. the removal passes stale-tree" || fail "6c. stale-tree rc=$rc: $g_out"
git clone -q "$U/origin.git" "$U/bare-msg" 2>/dev/null
git -C "$U/bare-msg" -c user.name=t -c user.email=t@example.test commit -q --amend -m "$(git -C "$U/bare-msg" log -1 --format=%B | sed '/^Undoes:/d')"
g_out=$(stale "$U/bare-msg"); rc=$?
[[ $rc != 0 ]] && grep -q 'REFUSED .* undoes 4 paths' <<<"$g_out" && pass "6c. CONTROL: the same commit without the line is refused by stale-tree" || fail "6c. control rc=$rc: $g_out"
# added again; then other commits change the same list line, one with a
# look-alike host and one whose subject claims the add
c2=$(ucommit "t1, gone" "back again")
ucommit "t1, gone, gone-2" "another host" >/dev/null; c3=$(ucommit "t1, gone, gone-2, x1, x2" "dev tenant host +gone")
upush "t1, gone-2, x1, x2"
[[ $rc == 0 && "$undo" == "Undoes: $c2" ]] && pass "6c. CONTROL: the newest add is named, not an older one, a look-alike host or a later commit that claims it" || fail "6c. rc=$rc undo=[$undo] want $c2 :: $out"
upush "t1, gone-2, new1"
[[ $rc == 0 && "$undo" == "Undoes: $c3" ]] && pass "6c. two hosts added by one commit give one line, the add beside them none" || fail "6c. rc=$rc undo=[$undo] want $c3 :: $out"
upush "t1, gone-2, new1, new2"
[[ $rc == 0 && -z "$undo" ]] && ! grep -q 'no commit found' <<<"$out" && pass "6c. CONTROL: an add writes no Undoes line" || fail "6c. add rc=$rc undo=[$undo] :: $out"
# a hidden workspace: its placeholder in the cnf, its slug only in the overlay
printf 'workspaces:\n  ws-hidden-07: zq-hush\n' >"$T/ovl-undo.yaml"
c4=$(ucommit "t1, ws-hidden-07" "a hidden one"); uset t1
out=$(SNIPPET='do_spl_cloud_cnf; spl_th_cnf_publish orc "dev tenant host -zq-hush (workspace deletion)"' in_orc REAL_PUSH=1 APP_PATH="$U/wc" SPL_PRIVATE_CNF="$T/ovl-undo.yaml" 2>&1); rc=$?
body=$(git -C "$U/origin.git" log -1 --format=%B master)
[[ $rc == 0 ]] && grep -qx "Undoes: $c4" <<<"$body" && ! grep -q zq-hush <<<"$body$out" && pass "6c. a hidden workspace: the line is there, its name in neither the message nor the log" || fail "6c. hidden rc=$rc: $body :: $out"
# a shallow clone whose first commit already lists the host: that is no add
ucommit "t1, ws-hidden-07" "listed again" >/dev/null; ucommit "t1, ws-hidden-07, x3" "the shallow tip" >/dev/null
rm -rf "$U/wc"; git clone -q --depth 1 "file://$U/origin.git" "$U/wc" 2>/dev/null
upush "t1, x3" SPL_PRIVATE_CNF="$T/ovl-undo.yaml"
[[ $rc == 0 && -z "$undo" && "$(git -C "$U/origin.git" log -1 --format=%s master)" == *'hosts edit' && "$(grep -c 'WARN CNF push: no commit found that added: ws-hidden-07;' <<<"$out")" == 1 ]] && ! grep -q zq-hush <<<"$out" &&
  pass "6c. a shallow clone: no line, one WARN, the push still lands" || fail "6c. shallow rc=$rc undo=[$undo] :: $out"
# provision: a push that does not land fails the run and marks the tenant failed, no apply
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 STUB_PUSH_RC=1 STUB_PLAN_019="$P_ADD" 2>&1); rc=$?
[[ $rc != 0 ]] && ! grep -q do-provision "$STUB_LOG" && grep -q 'MARK newt failed' "$T/mark.log" &&
  pass "provision CONTROL: a failed cnf push -> non-zero, no apply, tenant failed" || fail "provision over a failed push rc=$rc: $(cat "$STUB_LOG") $(cat "$T/mark.log")"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 CNF_PUSH=0 2>&1); rc=$?
[[ $rc == 0 ]] && ! grep -q PUSH "$T/mark.log" && grep -q 'WARN CNF_PUSH=0: the cnf edit stays UNCOMMITTED' <<<"$out" &&
  pass "CNF_PUSH=0: no push, said loudly" || fail "CNF_PUSH=0 rc=$rc: $out"

# --- 7. deprovision -----------------------------------------------------------
reset
out=$(SNIPPET='do_spl_tenant_host_deprovision' in_orc TENANT_ID=t1 DRY_RUN=0 STUB_EXISTS=1 2>&1); rc=$?
[[ $rc != 0 && ! -s "$STUB_LOG" ]] && cmp -s "$ORIG" "$CNF" && pass "deprovision refuses while the tenant row exists" || fail "deprovision of a live tenant rc=$rc: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_deprovision' in_orc TENANT_ID=t1 DRY_RUN=0 STUB_EXISTS=0 2>&1); rc=$?
[[ $rc == 0 ]] && ! grep -q 'still exists' <<<"$out" && grep -q 'MARK t1 removed' "$T/mark.log" &&
  pass "deprovision CONTROL: count 0 behind the proxy's INFO line on stdout is a deleted tenant (seed-search), not 'still exists'" || fail "deleted tenant refused rc=$rc: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_deprovision' in_orc TENANT_ID=t1 DRY_RUN=0 STUB_EXISTS_RAW='INFO Cloud SQL proxy up' 2>&1); rc=$?
[[ $rc != 0 && ! -s "$STUB_LOG" ]] && grep -q 'no count in the answer' <<<"$out" && pass "deprovision: an answer with no count fails closed" || fail "no count rc=$rc: $out"
ex_sql="$(sed -n '/^_spl_th_tenant_exists()/,/^}/p' "$PROJ_ROOT/src/bash/run/spl-tenant-host-deprovision.func.sh")"
grep -q "SELECT 'exists', count(\*) FROM tenants" <<<"$ex_sql" && grep -q 'BEGIN TRANSACTION READ ONLY' <<<"$ex_sql" &&
  pass "deprovision: the exists read is tagged and read only" || fail "exists SQL: $ex_sql"
reset
out=$(SNIPPET='do_spl_tenant_host_deprovision' in_orc TENANT_ID=t1 DRY_RUN=0 STUB_EXISTS=0 STUB_PLAN_019="$P_DEL" 2>&1); rc=$?
[[ $rc == 0 ]] && ! yq -e '.env.dns.mapped_tenants | any_c(. == "t1")' "$CNF" >/dev/null 2>&1 && grep -q 'MARK t1 removed' "$T/mark.log" &&
  pass "deprovision: t1 out of cnf, only its own destroy admitted, marked removed" || fail "deprovision rc=$rc: $out"
! yq -e '.env.steps."052-gcs-workspace-docs".workspaces | any_c(. == "t1")' "$CNF" >/dev/null 2>&1 &&
  pass "deprovision: t1 out of the 052 docs workspaces too (no orphan entry for the entry-point check)" || fail "deprovision kept t1's docs entry"
reset
P_DEL52=$'  # google_storage_bucket.workspace_docs["t1"] will be destroyed\n  # google_storage_bucket_iam_member.hub_workspace_docs_object_admin["t1"] will be destroyed\nPlan: 0 to add, 0 to change, 2 to destroy.'
out=$(SNIPPET='do_spl_tenant_host_deprovision' in_orc TENANT_ID=t1 DRY_RUN=0 STUB_EXISTS=0 STUB_PLAN_052="$P_DEL52" 2>&1); rc=$?
[[ $rc == 0 ]] && grep -qx 'do-provision 052' "$STUB_LOG" && pass "deprovision: t1's own docs bucket + IAM member destroy is admitted" || fail "deprovision 052 rc=$rc: $(cat "$STUB_LOG") :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_deprovision' in_orc TENANT_ID=t1 DRY_RUN=0 STUB_EXISTS=0 STUB_PLAN_052="${P_DEL52//\"t1\"/\"other\"}" 2>&1); rc=$?
[[ $rc != 0 ]] && ! grep -q do-provision "$STUB_LOG" && pass "deprovision CONTROL: another workspace's docs bucket destroy is refused, nothing applied" || fail "foreign bucket destroy rc=$rc: $(cat "$STUB_LOG")"

# --- 7a. MARK_ONLY runs no make at all (SPL-959 infra freeze) ----------------------
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=t1 DRY_RUN=0 MARK_ONLY=1 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && cmp -s "$ORIG" "$CNF" && grep -q 'MARK t1 ready' "$T/mark.log" &&
  pass "MARK_ONLY: no make call, cnf untouched, domain + probe -> ready" || fail "MARK_ONLY rc=$rc: $(cat "$STUB_LOG") :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 MARK_ONLY=1 2>&1); rc=$?
[[ $rc != 0 && ! -s "$STUB_LOG" ]] && cmp -s "$ORIG" "$CNF" && ! grep -q 'MARK newt' "$T/mark.log" &&
  pass "MARK_ONLY CONTROL: an unmapped tenant is refused, nothing marked" || fail "MARK_ONLY unmapped rc=$rc: $out"

# --- 7b. the apex tenant maps nothing (SPL-959) -----------------------------------
reset
out=$(SNIPPET='do_spl_probe_wui_host() { echo "PROBE $HOST" >>'"$T"'/mark.log; }; do_spl_tenant_host_provision' in_orc TENANT_ID=apex0 DRY_RUN=0 2>&1); rc=$?
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && cmp -s "$ORIG" "$CNF" && grep -qx 'PROBE dev.example.test' "$T/mark.log" && grep -q 'MARK apex0 ready' "$T/mark.log" &&
  pass "the apex tenant: no make call, cnf untouched, the apex probed, marked ready" || fail "apex tenant rc=$rc: $(cat "$STUB_LOG") $(cat "$T/mark.log") :: $out"

# --- 8. do_spl_tenant_create chains the host (SPL-959) -------------------------
chain() { SNIPPET='do_spl_tenant_host_provision() { echo "PROVISION $TENANT_ID DRY_RUN=$DRY_RUN" >>'"$T"'/mark.log; }; do_spl_cloud_cnf; spl_tenant_create_host newt' in_orc "$@" >/dev/null 2>&1; echo $?; }
reset; sed -i 's/^      wui_tenant_hosts: .*/      wui_tenant_hosts: true/' "$CNF"; cp "$CNF" "$T/on0.yaml"
[[ $(chain) == 0 ]] && grep -qx 'PROVISION newt DRY_RUN=0' "$T/mark.log" && ! grep -q PUSH "$T/mark.log" && cmp -s "$T/on0.yaml" "$CNF" &&
  pass "tenant create chains the provision (DRY_RUN=0), which owns the cnf edit + push" || fail "chain on: $(cat "$T/mark.log")"
reset; sed -i 's/^      wui_tenant_hosts: .*/      wui_tenant_hosts: false/' "$CNF"; cp "$CNF" "$T/off.yaml"
[[ $(chain) == 0 ]] && ! grep -q PROVISION "$T/mark.log" && cmp -s "$T/off.yaml" "$CNF" &&
  pass "CONTROL: wui_tenant_hosts off -> no host, cnf untouched" || fail "chain off: $(cat "$T/mark.log")"
reset; sed -i 's/^      wui_tenant_hosts: .*/      wui_tenant_hosts: true/' "$CNF"; cp "$CNF" "$T/on.yaml"
[[ $(chain TENANT_HOST=0) == 0 ]] && ! grep -q PROVISION "$T/mark.log" && cmp -s "$T/on.yaml" "$CNF" &&
  pass "CONTROL: TENANT_HOST=0 -> no host, cnf untouched" || fail "chain TENANT_HOST=0: $(cat "$T/mark.log")"

# --- 9. SPL-5875: the cnf commit cites an issue key ---------------------------
# links <subject>: rc of the real commit-links check (form only, no hub) on a
# one-commit range carrying <subject>, in a throwaway repo
CL="$T/cl"; git init -q "$CL"; git -C "$CL" -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m base
links() {
  git -C "$CL" -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m "$1"
  SNIPPET='do_spl_commit_links_check' in_orc COMMIT_LINKS_REPO="$CL" COMMIT_LINKS_RANGE=HEAD~1..HEAD COMMIT_LINKS_HUB=none COMMIT_LINKS_TENANT=t1 COMMIT_LINKS_PREFIX=SPL >"$T/cl.out" 2>&1
}
reset
SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 TH_ISSUE=SPL-5875 STUB_PLAN_019="$P_ADD" STUB_PLAN_025="$P_ADD" >/dev/null 2>&1
sub_p="$(sed -n 's/^PUSH //p' "$T/mark.log")"
reset
SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 TH_ISSUE=SPL-5877 STUB_ROWS=$'row newt pending manual' STUB_PLAN_019="$P_ADD" STUB_PLAN_025="$P_ADD" >/dev/null 2>&1
sub_r="$(sed -n 's/^PUSH //p' "$T/mark.log")"
[[ "$sub_p" == "cnf(orc, SPL-5875): dev tenant host +newt (do_spl_tenant_host_provision)" &&
   "$sub_r" == "cnf(024, SPL-5877): dev tenant hosts +newt (do_spl_tenant_host_reconcile)" ]] &&
  pass "9. both actions put TH_ISSUE in the cnf commit's subject scope" || fail "9. subjects: [$sub_p] [$sub_r]"
for sub in "$sub_p" "$sub_r"; do
  links "$sub"; rc=$?
  [[ -n "$sub" && $rc == 0 ]] && grep -q 'COMMIT_LINKS_CHECK hub=none .* ok=1 fail=0' "$T/cl.out" &&
    pass "9. commit-links passes '$sub'" || fail "9. commit-links rc=$rc on '$sub': $(cat "$T/cl.out")"
done
links "cnf(orc): dev tenant host +newt (do_spl_tenant_host_provision)"; rc=$?
[[ $rc == 3 ]] && grep -q 'names no SPL-<n> issue key' "$T/cl.out" &&
  pass "9. CONTROL: master's keyless subject is refused by commit-links (rc 3)" || fail "9. keyless subject rc=$rc: $(cat "$T/cl.out")"

reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 TH_ISSUE= 2>&1); rc=$?
[[ $rc != 0 && ! -s "$STUB_LOG" && ! -s "$T/mark.log" ]] && cmp -s "$ORIG" "$CNF" && grep -q 'FATAL TH_ISSUE must be' <<<"$out" &&
  pass "9. provision without TH_ISSUE: FATAL, no cnf edit, no make, no push, nothing marked" || fail "9. provision no key rc=$rc make=[$(cat "$STUB_LOG")] marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 TH_ISSUE='SPL-1; x' 2>&1); rc=$?
[[ $rc != 0 && ! -s "$STUB_LOG" ]] && cmp -s "$ORIG" "$CNF" && pass "9. CONTROL: a TH_ISSUE that is not a key is refused the same way" || fail "9. bad key rc=$rc :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 TH_ISSUE= STUB_ROWS=$'row t1 pending manual\nrow newt pending manual' 2>&1); rc=$?
[[ $rc != 0 && ! -s "$STUB_LOG" && ! -s "$T/mark.log" ]] && cmp -s "$ORIG" "$CNF" && grep -q 'FATAL TH_ISSUE must be' <<<"$out" &&
  pass "9. reconcile with an add and no TH_ISSUE: FATAL before any check, cnf edit, make or push" || fail "9. reconcile no key rc=$rc make=[$(cat "$STUB_LOG")] marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 TH_ISSUE= STUB_ROWS=$'row t1 pending manual' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'MARK t1 ready' "$T/mark.log" &&
  pass "9. CONTROL: a check-only reconcile commits nothing and needs no TH_ISSUE" || fail "9. check-only no key rc=$rc :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 TH_ISSUE= CNF_PUSH=0 STUB_PLAN_019="$P_ADD" STUB_PLAN_025="$P_ADD" 2>&1); rc=$?
[[ $rc == 0 ]] && ! grep -q PUSH "$T/mark.log" && pass "9. CONTROL: CNF_PUSH=0 commits nothing and needs no TH_ISSUE" || fail "9. CNF_PUSH=0 rc=$rc :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt TH_ISSUE= 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'needs TH_ISSUE=<issue key>' <<<"$out" && cmp -s "$ORIG" "$CNF" &&
  pass "9. provision DRY_RUN without TH_ISSUE says a real run needs it" || fail "9. dry no key rc=$rc :: $out"
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt 2>&1)
! grep -q 'needs TH_ISSUE' <<<"$out" && pass "9. CONTROL: with TH_ISSUE the dry run asks for nothing" || fail "9. dry with key :: $out"
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc TH_ISSUE= STUB_ROWS=$'row newt pending manual' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'needs TH_ISSUE=<issue key>' <<<"$out" && cmp -s "$ORIG" "$CNF" &&
  pass "9. reconcile DRY_RUN with an add and no TH_ISSUE says a real run needs it" || fail "9. reconcile dry no key rc=$rc :: $out"

# SPL-5895: the prefix is cnf env.hub.commit_issue_prefix, as commit-links reads it
reset
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 TH_ISSUE=ABC-1 2>&1); rc=$?
[[ $rc != 0 && ! -s "$STUB_LOG" && ! -s "$T/mark.log" ]] && cmp -s "$ORIG" "$CNF" && grep -q 'FATAL TH_ISSUE must be the SPL-<n> issue key' <<<"$out" &&
  pass "9. provision with a wrong-prefix TH_ISSUE (ABC-1): FATAL, no cnf edit, no make, no push" || fail "9. provision ABC-1 rc=$rc make=[$(cat "$STUB_LOG")] marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 TH_ISSUE=ABC-1 STUB_ROWS=$'row t1 pending manual\nrow newt pending manual' 2>&1); rc=$?
[[ $rc != 0 && ! -s "$STUB_LOG" && ! -s "$T/mark.log" ]] && cmp -s "$ORIG" "$CNF" && grep -q 'FATAL TH_ISSUE must be the SPL-<n> issue key' <<<"$out" &&
  pass "9. reconcile with an add and a wrong-prefix TH_ISSUE (ABC-1): FATAL before any change" || fail "9. reconcile ABC-1 rc=$rc make=[$(cat "$STUB_LOG")] marks=[$(cat "$T/mark.log")] :: $out"
reset
out=$(SNIPPET='do_spl_tenant_host_reconcile' in_orc TH_ISSUE=ABC-1 STUB_ROWS=$'row newt pending manual' 2>&1); rc=$?
[[ $rc == 0 ]] && grep -q 'needs TH_ISSUE=<issue key> (e.g. SPL-123' <<<"$out" && cmp -s "$ORIG" "$CNF" &&
  pass "9. reconcile DRY_RUN with a wrong-prefix TH_ISSUE says a real run needs an SPL key" || fail "9. reconcile dry ABC-1 rc=$rc :: $out"
reset
SNIPPET='do_spl_tenant_host_reconcile' in_orc DRY_RUN=0 TH_ISSUE=ABC-1 COMMIT_LINKS_PREFIX=ABC STUB_ROWS=$'row newt pending manual' STUB_PLAN_019="$P_ADD" STUB_PLAN_025="$P_ADD" >/dev/null 2>&1
[[ "$(sed -n 's/^PUSH //p' "$T/mark.log")" == "cnf(024, ABC-1): dev tenant hosts +newt (do_spl_tenant_host_reconcile)" ]] &&
  pass "9. CONTROL: the prefix is read, not fixed: COMMIT_LINKS_PREFIX=ABC lets ABC-1 through" || fail "9. ABC prefix: $(cat "$T/mark.log")"
reset; mv "$PRD_JSON" "$PRD_JSON.off"
out=$(SNIPPET='do_spl_tenant_host_provision' in_orc TENANT_ID=newt DRY_RUN=0 TH_ISSUE=SPL-1 2>&1); rc=$?
mv "$PRD_JSON.off" "$PRD_JSON"
[[ $rc != 0 && ! -s "$STUB_LOG" && ! -s "$T/mark.log" ]] && cmp -s "$ORIG" "$CNF" && grep -q 'FATAL no issue key prefix for TH_ISSUE' <<<"$out" &&
  pass "9. no cnf commit_issue_prefix: FATAL before any change" || fail "9. no prefix rc=$rc make=[$(cat "$STUB_LOG")] :: $out"

# tenant create: refused before its keys (the CLI step) when it would chain the host
tc() { SNIPPET='do_spl_cloud_cnf; _spl_tenant_create_target() { url=https://newt.dev.example.test; }; _spl_tenant_create_cli() { echo CLI >>'"$T"'/mark.log; return 1; }; do_spl_tenant_create' in_orc ENV=dev TENANT_ID=newt DRY_RUN=0 "$@" 2>&1; }
reset; sed -i 's/^      wui_tenant_hosts: .*/      wui_tenant_hosts: true/' "$CNF"
out=$(tc TH_ISSUE=); rc=$?
[[ $rc != 0 && ! -s "$T/mark.log" ]] && grep -q 'FATAL TH_ISSUE must be' <<<"$out" &&
  pass "9. tenant create that chains the host, no TH_ISSUE: refused before its keys" || fail "9. create no key rc=$rc marks=[$(cat "$T/mark.log")] :: $out"
reset; sed -i 's/^      wui_tenant_hosts: .*/      wui_tenant_hosts: true/' "$CNF"
tc TH_ISSUE=SPL-1 >/dev/null; grep -qx CLI "$T/mark.log" && pass "9. CONTROL: with TH_ISSUE the create goes on to its keys" || fail "9. create with key: $(cat "$T/mark.log")"
reset; sed -i 's/^      wui_tenant_hosts: .*/      wui_tenant_hosts: true/' "$CNF"
tc TH_ISSUE= TENANT_HOST=0 >/dev/null; grep -qx CLI "$T/mark.log" && pass "9. CONTROL: TENANT_HOST=0 chains no host and needs no TH_ISSUE" || fail "9. create TENANT_HOST=0: $(cat "$T/mark.log")"
reset; sed -i 's/^      wui_tenant_hosts: .*/      wui_tenant_hosts: false/' "$CNF"
tc TH_ISSUE= >/dev/null; grep -qx CLI "$T/mark.log" && pass "9. CONTROL: wui_tenant_hosts off chains no host and needs no TH_ISSUE" || fail "9. create hosts off: $(cat "$T/mark.log")"
reset

# --- 10. SPL-10288: the cost of in_orc, processes counted, never seconds ------
# a counter in front of the tools a run file starts while it loads
mkdir -p "$T/count"
for b in dirname basename readlink git id sed awk cat date; do
  printf '#!%s\necho %s >>"$T_STARTED"\nexec %s "$@"\n' "$BASH" "$b" "$(command -v "$b")" >"$T/count/$b"
done
chmod +x "$T/count/"*; : >"$T/started"
SNIPPET='dirname /control/x' in_orc PATH="$T/count:$T/bin:$PATH" T_STARTED="$T/started" >/dev/null 2>&1; n=$(wc -l <"$T/started")
(( n >= 1 && n <= 5 )) && pass "10. one in_orc call starts at most 5 processes to load its run files" ||
  fail "10. one in_orc call started $n processes (0 = nothing counted): $(sort "$T/started" | uniq -c | tr '\n' ' ')"
[[ ! -s "$T/missing" ]] && pass "10. no case called a function of a run file IN_ORC_RUN leaves out" ||
  fail "10. add the run file of: $(sort -u "$T/missing" | tr '\n' ' ')"

[[ $fails == 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
