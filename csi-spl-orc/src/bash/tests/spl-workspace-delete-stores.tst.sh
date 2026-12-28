#!/usr/bin/env bash
# shellcheck disable=SC2319 # ok reads the $? of the condition before it, on purpose
#------------------------------------------------------------------------------
# Purpose: the stores of a full workspace deletion that are neither Postgres
#          nor GCS (spec 203 row B6, spl-workspace-delete-stores.func.sh),
#          offline: make (tf-runner), ssh, curl, gcloud and the DB are stubs,
#          the cnf is a synthetic one in a git repo with its own origin.
#   1. vm: the dry run plans only; DRY_RUN=0 destroys wsa's VM and takes it out
#      of the map; no entry = no make call; prd needs OWNER_GO. GATE: another
#      workspace's address, a create, an Error -> refused, the map unchanged
#   2. host: refused while the tenants row exists, FORCE=1 in the caller's env
#      included; else 052, 019, 025, the cnf push, the row, in that order; a
#      second run pushes nothing. GATE: another workspace's address in 052, 019
#      or 025 -> refused before that step's apply, the row kept
#      SPL-8978: the real push of the removal names the commit that added wsn
#   3. 021: the release disabled first, then the cnf entry, the state rm, the
#      plan, the apply; a sub-host site too, a look-alike name not. GATE: a
#      foreign address, a create -> no apply. A site that still answers stops
#      before the cnf. A run that died after the cnf edit is finished by the
#      next one
#   4. boxes: every box is tried, over ssh or here, a failed one is named; a
#      value that is not plain never reaches a shell
#   5. repo: the record (0600, live rows win, a gone workspace keeps it, none
#      = refused); the erase only with DELETE_REPO=1, a 404 read after it, a
#      second run is a no-op. RED CONTROL: csitea/csi-spl, this checkout's own
#      repository, one the tracked files name, one another workspace has rows
#      of, not primary, renamed, an unreadable check -> no DELETE is sent
#   6. clones: a clone and its worktree go; one with a second remote, another
#      repository and a protected slug stay
#   7. protected workspaces are refused by every step
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
FAKE="$T/app"; CD="$FAKE/csi-spl-cnf/csi-spl"; TF="$CD/dev/tf"
mkdir -p "$TF" "$CD/prd/tf" "$FAKE/csi-spl-orc" "$T/bin" "$T/var" "$T/spool"
ln -s "$PROJ_ROOT/src" "$FAKE/csi-spl-orc/src"
cat >"$CD/dev.env.yaml" <<'Y'
env:
  dns:
    mapped_tenants: [t1, wsa, wsb]

  steps:
    019-firebase-static-site:
      wui_default_tenant: "apex0"
    021-firebase-hosted-sites:
      sites:
        wsa:
          site_id: csi-spl-dev-wsa
          noindex: true
        shop.wsa:
          site_id: csi-spl-dev-shop-wsa
        notwsa:
          site_id: csi-spl-dev-notwsa

    # the docs buckets
    052-gcs-workspace-docs:
      workspaces: [t1, wsa, wsb]
Y
printf 'env:\n  steps:\n    021-firebase-hosted-sites:\n      sites:\n        wsa:\n          src_dir: /srv/wsa\n\n    019-x: {}\n' >"$CD/all.env.yaml"
printf 'env:\n  steps:\n    021-firebase-hosted-sites:\n      sites:\n        wsa:\n          site_id: csi-spl-prd-wsa\n' >"$CD/prd.env.yaml"
echo '{"env":{"hub":{"commit_issue_prefix":"SPL"}}}' >"$CD/prd.env.json"
for e in dev prd; do printf '# runtime-vars: workspace_vms\nenv = "%s"\n' "$e" >"$CD/$e/tf/062-gcp-workspace-vms.vars.tfvars"; done
g() { git -C "$FAKE" -c user.name=t -c user.email=t@example.com "$@"; }
git init -q -b master "$FAKE" && g add csi-spl-cnf && g commit -q -m seed && git clone -q --bare "$FAKE" "$T/origin.git" && g remote add origin "$T/origin.git"

# the stub make: "<target> <step> [TARGET]" in the log; renders 019, 052 and
# 021 from the fake cnf; STUB_PLAN_<step> is the plan, default no changes
cat >"$T/bin/make" <<'S'
#!/usr/bin/env bash
tgt="" step="" t="" e=dev
for a in "$@"; do case "$a" in do-*) tgt="$a" ;; STEP=*) step="${a#STEP=}" ;; TARGET=*) t=" ${a#TARGET=}" ;; ENV=*) e="${a#ENV=}" ;; esac; done
echo "$tgt ${step%%-*}$t" >>"$STUB_LOG"
y="$CD/$e.env.yaml"
list() { yq -r "($1 // [])[]" "$y" | sed "s/\$/$2/" | jq -R . | jq -cs .; }
case "$tgt ${step%%-*}" in
  "do-generate-config-for-step 019") echo "additional_fqdns = $(list .env.dns.mapped_tenants .dev.example.test)" >"$CD/$e/tf/$step.vars.tfvars" ;;
  "do-generate-config-for-step 052") echo "workspaces = $(list '.env.steps."052-gcs-workspace-docs".workspaces' '')" >"$CD/$e/tf/$step.vars.tfvars" ;;
  "do-generate-config-for-step 021")
    echo "render $e" >>"$STUB_LOG"
    echo "sites = [$(yq -r '(.env.steps."021-firebase-hosted-sites".sites // {}) | keys | .[]' "$y" | sed 's/.*/{"name": "&"}/' | paste -sd,)]" >"$CD/$e/tf/$step.vars.tfvars" ;;
  "do-tf-plan 021") p="${STUB_PLAN_021:-}"; n="$(cat "$CD/021.name" 2>/dev/null)"
    if [[ -n "$p" ]]; then printf '%s\n' "$p"; elif [[ -z "$n" ]]; then echo "No changes. Your infrastructure matches the configuration."
    else printf '  # %s["%s"] will be destroyed\n' google_firebase_hosting_custom_domain.site "$n" google_dns_record_set.site_a "$n" google_dns_record_set.site_txt "$n"; echo "Plan: 0 to add, 0 to change, 3 to destroy."; fi ;;
  "do-tf-state-remove 021") n="${t#*[}"; tr -d '\\"]' <<<"$n" >"$CD/021.name"; [[ "${STUB_STATE:-ok}" == ok ]] && exit 0; echo "$STUB_STATE"; exit 1 ;;
  do-tf-plan*) echo "vms=${TF_VAR_workspace_vms:-}" >>"$STUB_LOG"; v="STUB_PLAN_${step%%-*}"; printf '%s\n' "${!v:-No changes. Your infrastructure matches the configuration.}" ;;
  do-provision*) [[ "$step" != 021-* ]] || rm -f "$CD/021.name"
    [[ "${STUB_APPLY_BAD:-}" != "${step%%-*}" ]] || { echo "Error: apply failed"; exit 1; }
    echo "Apply complete! Resources: 0 added, 0 changed, 2 destroyed." ;;
esac
exit 0
S
cat >"$T/bin/curl" <<'S'
#!/usr/bin/env bash
echo "curl $*" >>"$STUB_LOG"; cat >/dev/null 2>&1 <&0
case "$*" in
  *firebasehosting.googleapis.com*) echo "{\"name\":\"r1\",\"type\":\"${STUB_REL:-SITE_DISABLE}\"}" ;;
  *web.app*) printf '%s' "${STUB_CODE:-404}" ;;
esac
S
printf '#!/bin/bash\necho token\n' >"$T/bin/gcloud"
printf '#!/bin/bash\nwhile [[ "$1" == -o ]]; do shift 2; done\necho "ssh $*" >>"$STUB_LOG"; sed "s/^/script /" >>"$STUB_LOG"; [[ "$1" != "${STUB_SSH_BAD:-}" ]]\n' >"$T/bin/ssh"
# gh: $T/gh/<owner>_<repo> holds a repository's full name; no file = 404
cat >"$T/bin/gh" <<'S'
#!/usr/bin/env bash
echo "gh $*" >>"$STUB_LOG"
[[ -z "${STUB_GH:-}" ]] || { echo "$STUB_GH" >&2; exit 1; }
r=$(grep -oE 'repos/[^ ]+' <<<"$*"); f="$GH_DIR/$(tr / _ <<<"${r#repos/}")"
[[ -e "$f" ]] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
if [[ "$*" == *"-X DELETE"* ]]; then [[ -n "${STUB_GH_KEEP:-}" ]] || rm -f "$f"; else cat "$f"; fi
S
chmod +x "$T/bin/"*
export STUB_LOG="$T/calls.log" CD GH_DIR="$T/gh"
MAP="$T/var/dev.workspace-vms.json"
P062='  # google_compute_instance.workspace["wsa"] will be destroyed
  # google_service_account.workspace["wsa"] will be destroyed
Plan: 0 to add, 0 to change, 2 to destroy.'
P052='  # google_storage_bucket.workspace_docs["wsa"] will be destroyed
Plan: 0 to add, 0 to change, 1 to destroy.'
P019='  # google_firebase_hosting_custom_domain.additional["wsa.dev.example.test"] will be destroyed
Plan: 0 to add, 0 to change, 1 to destroy.'
P025='  # google_dns_record_set.cloud_run_mapping["wsa/A"] will be destroyed
  # google_dns_record_set.cloud_run_mapping["wsa/TXT"] will be destroyed
Plan: 0 to add, 0 to change, 2 to destroy.'
cat >"$T/runner.sh" <<'S'
set -uo pipefail
do_log() { echo "$*"; }; do_require_bin() { :; }
for f in "$R"/lib/bash/funcs/*.func.sh; do source "$f"; done
for f in spl-tenant-host-provision spl-tenant-host-deprovision spl-tenant-host-reconcile spl-private-ws-vm-provision \
  spl-private-ws-cancel wui-rollback spl-box-workspace-teardown spl-commit-links-check; do source "$R/src/bash/run/$f.func.sh"; done
do_spl_cloud_cnf() { SPL_ORG_APP=csi-spl SPL_FQDN=dev.example.test SPL_PROJECT=p SPL_STATE_DIR="$T" SPL_CNF="$T/resolved.yaml"; cp "$CD/$ENV.env.yaml" "$SPL_CNF"; }
do_gcp_pin_account() { GCP_ACCOUNT=sa@example.test; }
SPL_PROXY_DSN=x
spl_via_proxy() { echo "proxy up"; "$@"; }
_spl_th_tenant_exists() { echo "exists ${STUB_TENANT:-0}"; }
_spl_th_mark_sql() { echo "mark $2" >>"$STUB_LOG"; echo "prev ready 1"; }
spl_pg_env() {
  local q; q="$(cat)"; printf 'SQL %s\n%s\n' "$*" "$q" >>"$STUB_LOG"
  case "$q" in *wdel-shared*) echo "$STUB_SHARED" ;; *wdel-tenant*) echo "$STUB_REPOS" ;; *) echo "left ${STUB_LEFT:-0}" ;; esac
}
[[ "${REAL_PUSH:-0}" == 1 ]] || spl_th_cnf_push() { echo "push $1" >>"$STUB_LOG"; }
eval "$SN"
S
# run <snippet> [VAR=value]...: the libs and only the run files it needs, the
# cloud, DB and push edges stubbed; sets out and rc
run() {
  local sn="$1"; shift
  : >"$STUB_LOG"
  out=$(env PATH="$T/bin:$PATH" PROJ_PATH="$FAKE/csi-spl-orc" APP_PATH="$FAKE" ENV=dev SPOOL_ROOT="$T/spool" TH_ISSUE=SPL-1 \
    SPL_VAR_APP_DIR="$T/var" SPL_DESK_DIR=/srv/desk WS_VMS_MAP="$MAP" WDEL_SITE_WAIT_S=0 GITHUB_ACTIONS='' \
    T="$T" R="$PROJ_ROOT" "$@" SN="$sn" bash "$T/runner.sh" 2>&1 </dev/null); rc=$?
}

reset() { g checkout -q -- csi-spl-cnf; g clean -qfd csi-spl-cnf; rm -rf "${T:?}/var"/*; echo '{"wsa":"e2-small","wsb":"e2-small"}' >"$MAP"; }
called() { grep -qE -- "$1" "$STUB_LOG"; }
seq_of() { grep -E "$1" "$STUB_LOG" | tr '\n' ',' ; }
ok() { # <name> <condition result>: the run's output and calls on a failure
  if (($2 == 0)); then pass "$1"; else fail "$1: rc=$rc $(tail -4 <<<"$out") | calls: $(tr '\n' ';' <"$STUB_LOG" | cut -c1-500)"; fi
}

# --- 1. vm --------------------------------------------------------------------------
reset; before=$(cat "$MAP")
run 'spl_wdel_vm_down wsa' STUB_PLAN_062="$P062"
[[ $rc == 0 && "$(cat "$MAP")" == "$before" ]] && called '^do-tf-plan 062' && ! called do-provision; ok "vm: the dry run plans only" $?
run 'DRY_RUN=0 spl_wdel_vm_down wsa' STUB_PLAN_062="$P062"
[[ $rc == 0 && "$(jq -cS . "$MAP")" == '{"wsb":"e2-small"}' ]] && called '^do-provision 062' && called '^vms={"wsb":"e2-small"}$'; ok "vm: DRY_RUN=0 destroys wsa's VM and keeps wsb in the map" $?
run 'DRY_RUN=0 spl_wdel_vm_down wsa' STUB_PLAN_062="$P062"
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q 'has no 062 VM' <<<"$out"; ok "vm: a second run calls nothing" $?
reset
run 'DRY_RUN=0 spl_wdel_vm_down wsa' ENV=prd WS_VMS_MAP="$MAP"
[[ $rc != 0 && ! -s "$STUB_LOG" ]] && grep -q 'needs OWNER_GO' <<<"$out"; ok "vm: prd without OWNER_GO is refused" $?
gate_vm() { # <name> <plan>
  run 'DRY_RUN=0 spl_wdel_vm_down wsa' STUB_PLAN_062="$2"
  [[ $rc != 0 && "$(cat "$MAP")" == "$before" ]] && called '^do-tf-plan 062' && ! called do-provision; ok "GATE 062: $1 is refused, no apply, the map unchanged" $?
}
gate_vm "another workspace's VM" "${P062//\"wsa\"] will be destroyed$'\n'Plan/\"wsb\"] will be destroyed$'\n'Plan}"
gate_vm "a create" '  # google_compute_instance.workspace["wsb"] will be created
Plan: 1 to add, 0 to change, 0 to destroy.'
gate_vm "a plan with an Error" 'Error: Invalid value'

# --- 2. host --------------------------------------------------------------------------
host() { run 'DRY_RUN=0 spl_wdel_host_down wsa' STUB_PLAN_052="$P052" STUB_PLAN_019="$P019" STUB_PLAN_025="$P025" "$@"; }
reset
for f in 0 1; do
  host STUB_TENANT=1 FORCE=$f
  [[ $rc != 0 ]] && ! called 'do-|push|SQL|mark|curl' && g diff --quiet; ok "host: refused while the tenants row exists (caller's FORCE=$f)" $?
done
host TH_ISSUE=none
[[ $rc != 0 && ! -s "$STUB_LOG" ]] && g diff --quiet; ok "host: no issue key for the cnf commit is refused before any change" $?
run 'spl_wdel_host_down wsa'
[[ $rc == 0 ]] && ! called 'do-|push|SQL|mark|curl' && g diff --quiet && grep -q 'shop.wsa|csi-spl-dev-shop-wsa wsa|csi-spl-dev-wsa' <<<"$out" && ! grep -q notwsa <<<"$out"; ok "host: the dry run changes nothing and names wsa's two 021 sites only" $?
host
got=$(seq_of '^(do-(tf-plan|provision|tf-state-remove)|mark|push|SQL|curl.*SITE_DISABLE)' | sed -E 's/curl[^,]*,[^,]*sites\/([a-z-]+)[^,]*/disable \1/g')
want='do-tf-plan 052,do-provision 052,do-tf-plan 019,do-provision 019,do-tf-plan 025,do-provision 025,mark removed,push cnf(orc, SPL-1): dev tenant host -wsa (workspace deletion),disable csi-spl-dev-shop-wsa,do-tf-state-remove 021 google_firebase_hosting_site.site[\"shop.wsa\"],do-tf-plan 021,do-provision 021,disable csi-spl-dev-wsa,do-tf-state-remove 021 google_firebase_hosting_site.site[\"wsa\"],do-tf-plan 021,do-provision 021,SQL x psql -X -q -At -F   -v ON_ERROR_STOP=1 -v t=wsa,'
[[ $rc == 0 && "$got" == "$want" ]] && called "SET LOCAL app.rls_scope = 'operator'" && called "status = 'removed'"; ok "host: 052, 019, 025, the cnf push, each 021 site, then the row" $?
[[ "$(yq -r '.env.dns.mapped_tenants | join(",")' "$CD/dev.env.yaml")" == t1,wsb && "$(yq -r '.env.steps."021-firebase-hosted-sites".sites | keys | join(",")' "$CD/dev.env.yaml")" == notwsa ]] &&
  grep -q '# the docs buckets' "$CD/dev.env.yaml"; ok "host: the cnf keeps t1, wsb, the look-alike site and its comments" $?
[[ "$(yq -r '.env.steps."021-firebase-hosted-sites".sites | length' "$CD/all.env.yaml")" == 0 && "$(yq -r '.env.steps."021-firebase-hosted-sites".sites.wsa | .site_id + " " + .src_dir' "$CD/prd.env.yaml")" == 'csi-spl-prd-wsa /srv/wsa' ]] &&
  called '^render prd$'; ok "021: prd still lists the site, so the shared src_dir moved into its entry and prd is rendered" $?
grep -q 'UNCOMMITTED' <<<"$out" && [[ ! -e "$T/var/workspace-delete/dev-wsa.sites" ]]; ok "021: the uncommitted cnf is said, the record is gone" $?
g add csi-spl-cnf; g commit -q -m removed; g push -q origin master
host STUB_PLAN_052= STUB_PLAN_019= STUB_PLAN_025=
[[ $rc == 0 ]] && ! called 'push|do-provision|curl'; ok "host: a second run applies and pushes nothing" $?
g reset -q --hard HEAD~1; g push -q -f origin master
reset; sed -i 's/, wsb\]/, wsb, wsn]/' "$CD/dev.env.yaml"; echo '{}' >"$CD/dev.env.json"
for f in 019-firebase-static-site 025-gcp-dns-zone 052-gcs-workspace-docs; do echo "x = 1" >"$TF/$f.vars.tfvars"; done
g add csi-spl-cnf; g commit -q -m 'a new workspace'; g push -q origin master; made=$(g rev-parse HEAD)
run 'do_spl_cloud_cnf; spl_th_tenant_set "$CD/dev.env.yaml" del wsn && spl_wdel_host_publish wsn' REAL_PUSH=1 SPL_TH_PUSH_BACKOFF=0
[[ $rc == 0 && "$(git -C "$T/origin.git" log -1 --format=%B master | grep '^Undoes:')" == "Undoes: $made" ]] && ! grep -q wsn "$CD/dev.env.yaml"; ok "host: the pushed removal names the commit that added the workspace" $?
g reset -q --hard "$made~1"; g push -q -f origin master
reset; host STUB_LEFT=1
[[ $rc != 0 ]] && grep -q "still holds 'wsa'" <<<"$out"; ok "host: a tenant_hosts row left behind fails" $?
gate_host() { # <step> <plan>: wsb's address planned next to wsa's
  reset; host "STUB_PLAN_$1=$2"
  [[ $rc != 0 ]] && called "^do-tf-plan $1" && ! called "^do-provision $1" && ! called 'mark removed|push|SQL'; ok "GATE $1: another workspace's address is refused before the apply, the row kept" $?
}
gate_host 052 "${P052/Plan:/  # google_storage_bucket.workspace_docs[\"wsb\"] will be destroyed$'\n'Plan:}"
gate_host 019 "${P019/Plan:/  # google_firebase_hosting_custom_domain.additional[\"wsb.dev.example.test\"] will be destroyed$'\n'Plan:}"
gate_host 025 "${P025/Plan:/  # google_dns_record_set.cloud_run_mapping[\"wsb\/A\"] will be destroyed$'\n'Plan:}"

# --- 3. 021 -----------------------------------------------------------------------------
sites() { run 'do_spl_cloud_cnf; DRY_RUN=0 spl_wdel_sites_down wsa "$(spl_wdel_sites wsa)"' "$@"; }
gate_site() { # <name> <plan>
  reset; sites STUB_PLAN_021="$2"
  [[ $rc != 0 ]] && called '^do-tf-plan 021' && ! called do-provision; ok "GATE 021: $1 is refused, no apply" $?
}
gate_site "another site's domain" '  # google_firebase_hosting_custom_domain.site["notwsa"] will be destroyed
Plan: 0 to add, 0 to change, 1 to destroy.'
gate_site "a destroy of the site id" '  # google_firebase_hosting_site.site["shop.wsa"] will be destroyed
Plan: 0 to add, 0 to change, 1 to destroy.'
gate_site "a create" '  # google_dns_record_set.site_a["shop.wsa"] will be created
Plan: 1 to add, 0 to change, 0 to destroy.'
reset; sites STUB_CODE=200
[[ $rc != 0 ]] && grep -q 'still answers 200' <<<"$out" && ! called 'do-' && g diff --quiet; ok "021: a site that still answers stops before the cnf and terraform" $?
reset; sites STUB_REL=DEPLOY
[[ $rc != 0 ]] && ! called 'web.app|do-' && g diff --quiet; ok "021: an API answer that is no SITE_DISABLE release stops" $?
reset; sites STUB_APPLY_BAD=021
[[ $rc != 0 && -s "$T/var/workspace-delete/dev-wsa.sites" && "$(stat -c %a "$T/var/workspace-delete/dev-wsa.sites")" == 600 ]] && called '^do-provision 021'; ok "021: a failed apply keeps the record of the sites" $?
sites STUB_STATE='No matching objects found'
[[ $rc == 0 && "$(yq -r '.env.steps."021-firebase-hosted-sites".sites | keys | join(",")' "$CD/dev.env.yaml")" == notwsa ]] &&
  called 'state-remove 021 .*shop.wsa' && [[ ! -e "$T/var/workspace-delete/dev-wsa.sites" ]]; ok "021: the next run finishes the site that already left the cnf" $?
reset; sites STUB_STATE='Error acquiring the state lock'
[[ $rc != 0 ]] && ! called 'do-tf-plan'; ok "021: a state rm that failed for another reason stops before the plan" $?

# --- 4. boxes ----------------------------------------------------------------------------
B='spl_wdel_boxes_down wsa box-a box-b'
run "$B" DRY_RUN=0 CONFIRM_TENANT_ID=wsa BOX_SSH_BOX_A=op@box-a.example WDEL_DIR_BOX_B=/opt/x
[[ $rc == 0 ]] && called '^ssh op@box-a.example bash -s$' && called '^ssh box-b bash -s$' &&
  called '^script cd /srv/desk/csi-spl-orc && env ENV=dev TENANT_ID=wsa REPO_SLUG= CONFIRM_TENANT_ID=wsa DRY_RUN=0 ./run -a do_spl_box_workspace_teardown </dev/null$' && called '^script cd /opt/x/csi-spl-orc '; ok "boxes: each box gets the teardown action over ssh" $?
run "$B" STUB_SSH_BAD=box-a
[[ $rc != 0 ]] && called '^ssh box-b' && called 'DRY_RUN=1 ' && grep -q 'not off these boxes: box-a$' <<<"$out"; ok "boxes: box-a fails, box-b is still tried, box-a is named; the default is a dry run" $?
run "$B" 'CONFIRM_TENANT_ID=x; touch y'
[[ $rc != 0 && ! -s "$STUB_LOG" ]] && grep -q 'not a plain value: CONFIRM_TENANT_ID' <<<"$out"; ok "boxes: a value that is not plain reaches no shell" $?
run 'do_spl_box_workspace_teardown() { echo "here $TENANT_ID $DRY_RUN"; }; spl_wdel_boxes_down wsa local'
[[ $rc == 0 && ! -s "$STUB_LOG" ]] && grep -q '^here wsa 1$' <<<"$out"; ok "boxes: local runs here, without ssh" $?
run 'spl_wdel_boxes_down wsa'
[[ $rc != 0 ]] && grep -q 'no box named' <<<"$out"; ok "boxes: an empty box list is refused, not passed" $?

# --- 5. repo -------------------------------------------------------------------------------
g remote set-url origin 'git@github.com:Fake-Org/hub.git'
printf 'mirror: infra-org/tool.x\nother: fake-org/shop-web-extra\n' >"$FAKE/csi-spl-orc/refs.txt"; g add csi-spl-orc/refs.txt; g commit -q -m refs
REC="$T/var/workspace-delete/dev-wsa.repos.json"; SENT="${REC%.repos.json}.repo-delete-sent"
row() { printf 'wdel-repo {"slug":"%s","primary":%s,"provider":"%s","url":"%s"}\n' "$1" "${2:-true}" "${3:-github}" "${4:-https://github.com/$1}"; }
shared() { printf 'wdel-seen 3\nwdel-shared workspace_repos %s\nwdel-shared release_notes %s\nwdel-shared estate_deploys %s\nwdel-shared commit_human_time %s\nwdel-end' "$@"; }
NONE=$(shared 0 0 0 0)
rec() { run 'spl_wdel_repos_record wsa' STUB_REPOS="$1"; }
live() { printf 'wdel-tenant 1\n%s\nwdel-end' "$1"; }
erase() { run 'spl_wdel_repo_down wsa' DRY_RUN=0 DELETE_REPO=1 STUB_SHARED="$NONE" "$@"; }
sent() { called '-X DELETE'; }
fresh() { rm -rf "${REC%/*}" "$GH_DIR"; mkdir -p "$GH_DIR"; echo Fake-Org/shop-web >"$GH_DIR/fake-org_shop-web"; rec "$(live "${1:-$(row fake-org/shop-web)}")"; }
fresh
[[ $rc == 0 && "$(jq -r '.[0].slug' "$REC")" == fake-org/shop-web && "$(stat -c %a "$REC")" == 600 ]] && called 'BEGIN READ ONLY'; ok "repo: the rows are recorded, mode 0600, read only" $?
rec $'wdel-tenant 0\nwdel-end'
[[ $rc == 0 && "$(jq length "$REC")" == 1 ]]; ok "repo: once the workspace is gone the record stays" $?
rec "$(live "$(row fake-org/shop-new)")"
[[ $rc == 0 && "$(jq -r '.[].slug' "$REC")" == fake-org/shop-new ]]; ok "repo: live rows replace an older record" $?
rec $'wdel-tenant 1'
[[ $rc != 0 && "$(jq -r '.[].slug' "$REC")" == fake-org/shop-new ]]; ok "repo: a read cut short is refused, the record unchanged" $?
rm -f "$REC"; rec $'wdel-tenant 0\nwdel-end'
[[ $rc != 0 && ! -e "$REC" ]]; ok "repo: a gone workspace with no record is refused" $?
erase; [[ $rc != 0 ]] && ! sent; ok "repo: no record, no erase" $?

fresh; run 'spl_wdel_repo_down wsa' DELETE_REPO=1 STUB_SHARED="$NONE"
[[ $rc == 0 ]] && ! sent && [[ ! -e "$SENT" ]] && grep -q 'would erase https://github.com/fake-org/shop-web' <<<"$out"; ok "repo: the dry run sends no DELETE" $?
erase DELETE_REPO=0; [[ $rc == 0 ]] && ! called '^gh'; ok "repo: without DELETE_REPO=1 it is kept" $?
erase ENV=prd; [[ $rc != 0 && ! -s "$STUB_LOG" ]]; ok "repo: prd without OWNER_GO is refused" $?
erase; [[ $rc == 0 && ! -e "$GH_DIR/fake-org_shop-web" ]] && called '^gh api -X DELETE repos/fake-org/shop-web$'; ok "repo: erased, 404 read" $?
erase; [[ $rc == 0 ]] && ! sent; ok "repo: a second run sends nothing" $?
fresh; erase STUB_GH_KEEP=1; [[ $rc != 0 ]] && sent && grep -q 'still answers' <<<"$out"; ok "repo: a repository that still answers after the erase fails" $?
fresh "$(row fake-org/shop-web false)"; erase; [[ $rc != 0 ]] && ! sent; ok "check 4: not primary is refused" $?
rec "$(live "")"; erase; [[ $rc == 0 ]] && ! called '^gh'; ok "repo: a workspace with no repository passes" $?
for p in csitea/csi-spl fake-org/hub infra-org/tool.x; do
  fresh "$(row "$p")"; echo "$p" >"$GH_DIR/${p/\//_}"
  erase; [[ $rc != 0 ]] && ! sent && grep -q "$p is protected" <<<"$out"; ok "RED CONTROL check 1: $p is refused before the DELETE" $?
done
i=0
for n in workspace_repos release_notes estate_deploys commit_human_time; do
  c=(0 0 0 0); c[i++]=2; fresh
  erase STUB_SHARED="$(shared "${c[@]}")"; [[ $rc != 0 ]] && ! sent && grep -q "is shared.*$n 2" <<<"$out"; ok "RED CONTROL checks 2, 3: another workspace's $n rows refuse" $?
done
fresh
erase STUB_SHARED="${NONE/seen 3/seen 0}"; [[ $rc != 0 ]] && ! sent; ok "a sharing check that sees no row at all is refused" $?
erase STUB_SHARED="${NONE%wdel-end}"; [[ $rc != 0 ]] && ! sent; ok "a sharing check cut short is refused" $?
erase STUB_SHARED="$(grep -v estate_deploys <<<"$NONE")"; [[ $rc != 0 ]] && ! sent; ok "a sharing check with a table missing is refused" $?
echo Fake-Org/renamed >"$GH_DIR/fake-org_shop-web"; erase; [[ $rc != 0 ]] && ! sent && grep -q 'answers as fake-org/renamed' <<<"$out"; ok "a renamed repository is refused" $?
rm -f "$GH_DIR/fake-org_shop-web"; erase; [[ $rc != 0 ]] && ! sent; ok "a 404 before our own DELETE is refused" $?
fresh; erase STUB_GH='gh: HTTP 403'; [[ $rc != 0 ]] && ! sent; ok "GitHub not readable is refused" $?
fresh "$(row fake-org/shop-web true gitlab https://gitlab.com/fake-org/shop-web)"; erase; [[ $rc != 0 ]] && ! called '^gh'; ok "a repository that is not on GitHub is refused" $?

# --- 6. clones --------------------------------------------------------------------------------
O="$T/org" W="$T/wt"; mkdir -p "$O" "$W/lane"
mk() { git init -q -b main "$1" && git -C "$1" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m x && git -C "$1" remote add origin "$2"; }
mk "$O/shop-web" git@github.com:Fake-Org/shop-web.git
git -C "$O/shop-web" worktree add -q "$W/lane/shop" 2>/dev/null
mk "$O/two-remotes" https://github.com/fake-org/shop-web; git -C "$O/two-remotes" remote add up https://github.com/fake-org/other
mk "$O/extra" https://github.com/fake-org/shop-web-extra.git
mk "$O/hub" git@github.com:fake-org/hub.git
clones() { run "$1" SPL_ORG_DIR="$O" SPL_WT_ROOT="$W" SPL_WT_ROOTS="$W" "${@:2}"; }
clones 'spl_wdel_clones_down fake-org/shop-web'
[[ $rc == 0 && -d "$O/shop-web" && -d "$W/lane/shop" && "$(grep -c "^    $T" <<<"$out")" == 2 ]]; ok "clones: the dry run lists the clone and its worktree" $?
clones 'spl_wdel_clones_down fake-org/shop-web' DRY_RUN=0
[[ $rc == 0 && ! -e "$O/shop-web" && ! -e "$W/lane/shop" && -d "$O/two-remotes" && -d "$O/extra" && -d "$O/hub" ]]; ok "clones: both are removed; two remotes, a longer name and another repository stay" $?
clones 'spl_wdel_clones_down fake-org/hub' DRY_RUN=0
[[ $rc != 0 && -d "$O/hub" ]]; ok "clones: a protected repository is refused" $?
clones 'do_spl_box_workspace_teardown' TENANT_ID=wsa CONFIRM_TENANT_ID=wsa DRY_RUN=0 REPO_SLUG=fake-org/hub
[[ $rc != 0 && -d "$O/hub" ]] && grep -q 'is protected' <<<"$out"; ok "clones: the box action refuses a protected REPO_SLUG first" $?

# --- 7. protected -------------------------------------------------------------------------
bad=""
for fn in spl_wdel_vm_down spl_wdel_host_down spl_wdel_boxes_down spl_wdel_repos_record spl_wdel_repo_down; do
  for t in t1 csitea system; do
    run "DRY_RUN=0 $fn $t box-a"
    [[ $rc != 0 && ! -s "$STUB_LOG" ]] && grep -q 'is protected' <<<"$out" || bad+=" $fn/$t"
  done
done
[[ -z "$bad" ]] && pass "protected workspaces are refused by every step, nothing called" || fail "protected:$bad"

echo "=== $( ((fails)) && echo "$fails FAILED" || echo "all passed") ==="
exit $((fails > 0))
