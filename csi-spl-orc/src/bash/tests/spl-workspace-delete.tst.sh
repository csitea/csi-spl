#!/usr/bin/env bash
# shellcheck disable=SC2319 # ok reads the $? of the condition before it, on purpose
# shellcheck disable=SC2016 # the planted lines expand in the runner, on purpose
#------------------------------------------------------------------------------
# Purpose: do_spl_workspace_delete (spec 203 row B7) end to end, offline. The
#          action and the libraries of rows B5 and B6 run as they are over ONE
#          fake world on disk ($T/w): the hub's rows, buckets, DNS, the VM, two
#          boxes, a GitHub repository. gcloud, gh, make (tf-runner) and ssh are
#          stub programs, the hub's routes and the DB stub functions; each call
#          that changes something writes a MUT line.
#   1. the dry run counts every store and changes nothing; exit 0
#   2. the live run: the order of every change, exit 0, workspace wsb whole,
#      the journal line, the records emptied; a second run erases nothing
#   3. refused before any call: protected (exit 2, every spelling), the slug
#      not typed twice, prd without the owner's go, no issue key, bad values
#   4. refused after the inventory, nothing changed: the public dataset, a live
#      lane, a shared role, a VM only another box can destroy, a store or box not readable, a repository listed in
#      the other environment, that environment unreadable, gh without the scope
#   5. a failure in each phase stops there, and the next run finishes it
#   6. the re-count: one thing left in any store -> exit 3, that store named
#   7. RED CONTROLS: the guards taken out of a copy of the code, one by one;
#      the same checks then fail
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
# The sections run side by side, each group a process with a world of its own.
if [[ -z "${WDEL_PART:-}" ]]; then
  parts=("s_dry s_live s_before" s_refused s_again "s_recount s_red") pids=() bad=0
  for i in "${!parts[@]}"; do WDEL_PART="${parts[$i]}" bash "$0" >"$T/part-$i" 2>&1 & pids+=($!); done
  for i in "${!parts[@]}"; do wait "${pids[$i]}" || bad=1; cat "$T/part-$i"; done
  echo "=== $( ((bad)) && echo "FAILED" || echo "all passed") ==="
  exit "$bad"
fi
fails=0
FAKE="$T/app" CD="$T/app/csi-spl-cnf/csi-spl" W="$T/w" CODE="$T/code"
mkdir -p "$CD/dev/tf" "$CD/prd/tf" "$FAKE/csi-spl-orc" "$T/bin" "$CODE"
ln -s "$PROJ_ROOT/src" "$FAKE/csi-spl-orc/src"
OWN="lib/bash/funcs/spl-workspace-delete-facts lib/bash/funcs/spl-workspace-delete-count lib/bash/funcs/spl-workspace-delete-phases src/bash/run/spl-workspace-delete"
code() { local f; for f in $OWN; do cp "$PROJ_ROOT/$f.func.sh" "$CODE/"; done; }
code
for e in dev prd; do
  cat >"$CD/$e.env.yaml" <<Y
env:
  dns:
    mapped_tenants: [t1, wsa, wsb]
    api_fqdn: api.$e.example.test
  public_dataset:
    workspace_ids: [demo]
  steps:
    019-firebase-static-site:
      wui_default_tenant: "apex0"
    025-gcp-dns-zone:
      zone_name: z-$e
    050-gcs-files:
      files_bucket_name: b-files
    051-gcs-docs:
      docs_bucket_name: b-docs
    052-gcs-workspace-docs:
      bucket_prefix: b-ws-
      workspaces: [t1, wsa, wsb]
    053-gcs-public-dataset:
      public_bucket_name: b-pub
      staging_bucket_name: b-stg
Y
  printf '# runtime-vars: workspace_vms\nenv = "%s"\n' "$e" >"$CD/$e/tf/062-gcp-workspace-vms.vars.tfvars"
done
echo '{"env":{"hub":{"commit_issue_prefix":"SPL"}}}' >"$CD/dev.env.json"
g() { git -C "$FAKE" -c user.name=t -c user.email=t@example.com "$@"; }
git init -q -b master "$FAKE" && g add csi-spl-cnf && g commit -q -m seed && g remote add origin git@github.com:fake-org/hub.git

# --- the stub programs ------------------------------------------------------------
cat >"$T/bin/gcloud" <<'S'
#!/usr/bin/env bash
echo "gcloud $*" >>"$LOG"
[[ -z "${STUB_GCLOUD_BAD:-}" || "$*" != *"$STUB_GCLOUD_BAD"* ]] || { echo "ERROR: HTTPError 403" >&2; exit 1; }
u=""; for a in "$@"; do [[ "$a" != gs://* ]] || u="$a"; done
case "$*" in
  "storage buckets describe"*) [[ -e "$W/bucket/${u#gs://}" ]] && echo "${u#gs://}" || { echo "ERROR: $u not found: 404." >&2; exit 1; } ;;
  "storage ls"*) b="${u#gs://}"; b="${b%%/*}"
    [[ -e "$W/bucket/$b" ]] || { echo "ERROR: gs://$b not found: 404." >&2; exit 1; }
    o="$(P="${u%\*\*}" awk 'index($0, ENVIRON["P"]) == 1' "$W/objects")"
    [[ -n "$o" ]] || { echo "ERROR: One or more URLs matched no objects." >&2; exit 1; }
    if [[ "$*" == *--all-versions* ]]; then printf '%s\n' "$o"; else sed 's/#.*//' <<<"$o" | sort -u; fi ;;
  "storage rm"*) for a in "$@"; do [[ "$a" == gs://* ]] || continue
      echo "MUT rm $a" >>"$LOG"
      P="${a%\*\*}" awk 'index($0, ENVIRON["P"]) != 1' "$W/objects" >"$W/objects.n"; mv "$W/objects.n" "$W/objects"; done ;;
  "compute instances list"*) [[ ! -e "$W/vm" ]] || echo box-wsa ;;
  "dns record-sets list"*) cat "$W/dns" ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac
S
cat >"$T/bin/gh" <<'S'
#!/usr/bin/env bash
echo "gh $*" >>"$LOG"
if [[ "$*" == "api -i user" ]]; then printf 'HTTP/2.0 200 OK\r\nX-Oauth-Scopes: %s\r\n\r\n{}\n' "${STUB_SCOPES-repo, delete_repo}"; exit 0; fi
[[ -e "$W/repo" ]] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
if [[ "$*" == *"-X DELETE"* ]]; then echo "MUT gh delete ${*: -1}" >>"$LOG"; [[ -z "${STUB_GH_BAD:-}" ]] || exit 1; rm -f "$W/repo"; else echo Fake-Org/shop; fi
S
cat >"$T/bin/make" <<'S'
#!/usr/bin/env bash
tgt="" step=""
for a in "$@"; do case "$a" in do-*) tgt="$a" ;; STEP=*) step="${a#STEP=}" ;; esac; done
n="${step%%-*}"; echo "make $tgt $n" >>"$LOG"
y="$CD/$ENV.env.yaml"; tf="$CD/$ENV/tf/$step.vars.tfvars"
gone() { printf '  # %s will be destroyed\n' "$@"; echo "Plan: 0 to add, 0 to change, $# to destroy."; }
case "$tgt $n" in
  "do-generate-config-for-step 019") echo "additional_fqdns = $(yq -o json -I0 '.env.dns.mapped_tenants | map(. + ".dev.example.test")' "$y")" >"$tf" ;;
  "do-generate-config-for-step 052") echo "workspaces = $(yq -o json -I0 '.env.steps."052-gcs-workspace-docs".workspaces' "$y")" >"$tf" ;;
  "do-tf-plan 062") gone 'google_compute_instance.workspace["wsa"]' ;;
  "do-tf-plan 052") if [[ -e "$W/bucket/b-ws-wsa" ]]; then gone 'google_storage_bucket.workspace_docs["wsa"]'; else echo "No changes."; fi ;;
  "do-tf-plan 025") if [[ -s "$W/dns" ]]; then gone 'google_dns_record_set.cloud_run_mapping["wsa/A"]' 'google_dns_record_set.cloud_run_mapping["wsa/TXT"]'; else echo "No changes."; fi ;;
  do-tf-plan*) echo "No changes." ;;
  do-provision*) echo "MUT provision $n" >>"$LOG"
    [[ "${STUB_APPLY_BAD:-}" != "$n" ]] || { echo "Error: apply failed"; exit 1; }
    case "$n" in 062) rm -f "$W/vm" ;; 052) rm -f "$W/bucket/b-ws-wsa" ;; 025) : >"$W/dns" ;; esac
    echo "Apply complete! Resources: 0 added, 0 changed, 1 destroyed." ;;
esac
exit 0
S
cat >"$T/bin/ssh" <<'S'
#!/usr/bin/env bash
while [[ "$1" == -o ]]; do shift 2; done
s="$(cat)"; echo "ssh $1 $s" >>"$LOG"
[[ "$1" != "${STUB_SSH_BAD:-}" ]] || exit 255
box "$1" "$s"
S
# box <name> <text with DRY_RUN=n>: what the teardown action does on a box
cat >"$T/bin/box" <<'S'
#!/usr/bin/env bash
if [[ "$2" == *DRY_RUN=0* ]]; then
  [[ "$2" == *CONFIRM_TENANT_ID=wsa* && "$2" == *REPO_SLUG="${STUB_SLUG-fake-org/shop}"* ]] || { echo "bad call: $2"; exit 1; }
  echo "MUT box $1" >>"$LOG"; rm -f "$W/desk-$1"
elif [[ -e "$W/desk-$1" ]]; then echo "INFO DRY_RUN would stop the sidecar(s)"; fi
S
chmod +x "$T/bin/"*
export LOG="$T/calls.log" W CD

# --- the hub and its DB, and the runner --------------------------------------------
cat >"$T/runner.sh" <<'S'
set -uo pipefail
do_log() { echo "$*"; }; do_require_bin() { :; }
for f in "$R"/lib/bash/funcs/*.func.sh; do source "$f"; done
for f in spl-tenant-host-provision spl-tenant-host-deprovision spl-tenant-host-reconcile spl-private-ws-vm-provision spl-private-ws-cancel \
  spl-commit-links-check spl-public-dataset-publish spl-public-dataset-takedown; do source "$R/src/bash/run/$f.func.sh"; done
for f in "$CODE"/*.func.sh; do source "$f"; done
do_spl_cloud_cnf() {
  SPL_ORG_APP=csi-spl SPL_FQDN=$ENV.example.test SPL_PROJECT=p-$ENV; export SPL_PROJECT
  export SPL_STATE_DIR="${SPL_STATE_DIR:-$T/state-$ENV}"; mkdir -p "$SPL_STATE_DIR"
  export SPL_CNF="$SPL_STATE_DIR/resolved.yaml"; cp "$CD/$ENV.env.yaml" "$SPL_CNF"
}
do_gcp_pin_account() { export GCP_ACCOUNT="${GCP_ACCOUNT:-sa-$ENV}"; }
do_gcp_require_live_account() { :; }
do_spl_box_workspace_teardown() { box local "DRY_RUN=$DRY_RUN CONFIRM_TENANT_ID=$CONFIRM_TENANT_ID REPO_SLUG=$REPO_SLUG"; }
spl_wdel_host_publish() { echo "MUT cnf push" >>"$LOG"; eval "${STUB_AFTER:-}"; }
spl_via_proxy() { echo "db $ENV $GCP_ACCOUNT $1" >>"$LOG"; [[ "${STUB_DB_DOWN:-}" != "$ENV" ]] || return 1; echo "proxy up"; SPL_PROXY_DSN=x "$@"; }
spl_pg_env() {
  local q n=0 s=0; q="$(cat)"; [[ ! -e "$W/tenant" ]] || n=1
  case "$q" in
    *wdx-*) printf 'wdx-tenant %s\n' $n; ((n == 0)) || echo "wdx-key .edits/a b.md/11111111-1111-4111-8111-111111111111.md"
      printf 'wdx-fbox %s\n' box-a box-here; printf 'wdx-own-boxes 0\nwdx-lanes %s\nwdx-end\n' "${STUB_LANES:-0}" ;;
    *wdel-shared*) [[ "${STUB_SHARED:-}" != "$ENV" ]] || s=1
      echo "wdel-seen 3"; printf "wdel-shared %s $s\n" workspace_repos release_notes estate_deploys commit_human_time; echo wdel-end ;;
    *wdel-tenant*) echo "wdel-tenant $n"
      ((n == 0)) || echo 'wdel-repo {"slug":"fake-org/shop","primary":true,"provider":"github","url":"https://github.com/fake-org/shop"}'; echo wdel-end ;;
    *"DELETE FROM tenant_hosts"*) echo "MUT sql tenant_hosts" >>"$LOG"; echo "left 0" ;;
    *"INTO tenant_hosts"*) echo "MUT sql host mark" >>"$LOG"; echo "prev ready 1" ;;
    *"'exists'"*) echo "exists $n" ;;
    *) echo "unexpected sql: $q" >&2; return 9 ;;
  esac
}
spl_hub_operator_call() {
  local v="${2##*/}"; echo "hub $1 $2 ${3:-}" >>"$LOG"
  SPL_HUB_OP_STATUS=200 SPL_HUB_OP_BODY='{}'
  if [[ "${STUB_HUB_BAD:-}" == "$v" ]]; then SPL_HUB_OP_STATUS="${STUB_HUB_CODE:-500}" SPL_HUB_OP_BODY="{\"error\":\"${STUB_HUB_ERR:-internal}\",\"detail\":\"no\"}"; return 0; fi
  case "$v" in
    delete-inventory) if [[ -e "$W/tenant" ]]; then SPL_HUB_OP_BODY="{\"exists\":true,\"counts\":{\"messages\":7,\"tax_documents\":0,\"gcal_connections\":1},\"retained\":{},\"solo_accounts\":2,\"shared_accounts\":1,\"role_refs\":${STUB_ROLES:-0}}"
      else SPL_HUB_OP_BODY='{"exists":false,"counts":{},"retained":{},"solo_accounts":0,"shared_accounts":0,"role_refs":0}'; fi ;;
    freeze) echo "MUT hub freeze" >>"$LOG"; [[ -z "${STUB_REPO_MOVES:-}" ]] || STUB_SHARED=$ENV ;;
    delete) echo "MUT hub delete" >>"$LOG"; rm -f "$W/tenant"
      SPL_HUB_OP_BODY='{"deletion_id":"d-1","status":"in_progress","before":{"messages":7},"after":{"messages":0},"leftover":{}}' ;;
    delete-verify) SPL_HUB_OP_BODY='{"deletion_id":"d-1","status":"verified_zero","before":{"messages":7},"after":{"messages":0,"payment_checkouts":1},"retained":{"payment_checkouts":1},"leftover":{}}'
      [[ -z "${STUB_LEFT:-}" ]] || SPL_HUB_OP_BODY="{\"status\":\"incomplete\",\"leftover\":{\"$STUB_LEFT\":2}}" ;;
  esac
}
do_spl_workspace_delete
S
ST="$T/var/workspace-delete"
world() { # workspace wsa in every store, wsb beside it
  rm -rf "${T:?}/w" "${T:?}/var" "${T:?}/state-dev" "${T:?}/state-prd"
  mkdir -p "$W/bucket" "$T/var/062-gcp-workspace-vms"
  touch "$W"/{tenant,vm,repo,desk-box-a,desk-local} "$W/bucket/"{b-files,b-docs,b-pub,b-stg,b-ws-wsa,b-ws-wsb}
  printf 'A\nTXT\n' >"$W/dns"
  echo '{"wsa":"e2-small","wsb":"e2-small"}' >"$T/var/062-gcp-workspace-vms/dev.workspace-vms.json"
  printf 'gs://%s\n' 'b-files/t/wsa/files/a#1' 'b-files/tmp/wsa/n#1' 'b-files/t/wsb/files/b#1' 'b-docs/tree.json#1' \
    'b-docs/.edits/a b.md/11111111-1111-4111-8111-111111111111.md#1' 'b-docs/.edits/a b.md/22222222-2222-4222-8222-222222222222.md#1' \
    'b-ws-wsa/plan.md#1' 'b-ws-wsa/plan.md#2' 'b-ws-wsb/plan.md#1' >"$W/objects"
  g checkout -q -- csi-spl-cnf; g clean -qfd csi-spl-cnf
}
run() { # [VAR=value]...: the action; sets out and rc
  : >"$LOG"
  out=$(env PATH="$T/bin:$PATH" PROJ_PATH="$FAKE/csi-spl-orc" APP_PATH="$FAKE" ENV=dev TENANT_ID=wsa SPOOL_DESK_BOX=box-here COMMIT_LINKS_PREFIX=SPL \
    SPL_VAR_APP_DIR="$T/var" SPL_DESK_DIR=/srv/desk GITHUB_ACTIONS='' T="$T" R="$PROJ_ROOT" CODE="$CODE" "$@" bash "$T/runner.sh" 2>&1 </dev/null); rc=$?
}
live() { run DRY_RUN=0 CONFIRM_TENANT_ID=wsa TH_ISSUE=SPL-1 "$@"; }
muts() { sed -n 's/^MUT //p' "$LOG"; }
said() { grep -E -- "$1" <<<"$out" >/dev/null; }
quiet() { [[ -z "$(muts)" ]] && g diff --quiet; }
ok() { if (($2 == 0)); then pass "$1"; else fail "$1: rc=$rc $(tail -6 <<<"$out") | $(muts | tr '\n' ';' | cut -c1-400)"; fi; }

# --- the checks: t_* are run again by the red controls -------------------------------
t_dry() { world; run; ((rc == 0)) && quiet && said 'OK DRY_RUN nothing was changed'; }
none() { [[ ! -s "$LOG" ]]; }
t_protected() {
  local t
  for t in t1 csitea system T1 ' t1 ' CSITEA apex0; do
    world; live TENANT_ID="$t" CONFIRM_TENANT_ID="$t"; [[ $rc == 2 ]] && none || return 1
    run TENANT_ID="$t"; [[ $rc == 2 ]] && none || return 1
  done
}
t_go() { world; live ENV=prd; ((rc == 1)) && none && said 'needs OWNER_GO'; }
no() { world; run DRY_RUN=0 "${@:2}"; [[ $rc == 1 ]] && none; ok "refused, no call: $1" $?; }
# t_stop <text> [VAR=value]...: the live run changes nothing and says why
t_stop() { live "${@:2}"; [[ $rc == 1 ]] && quiet && said "$1"; }
stop() { world; t_stop "${@:2}"; ok "refused, nothing changed: $1" $?; }
t_vm_map() { world; echo '{"wsb":"e2-small"}' >"$T/var/062-gcp-workspace-vms/dev.workspace-vms.json"; t_stop 'private VM is not in this box'; }
t_other() { world; t_stop 'other environment' STUB_SHARED=prd; }
t_unread() { world; t_stop 'other environment' STUB_DB_DOWN=prd; }
t_dataset() { world; yq -i '.env.public_dataset.workspace_ids += ["wsa"]' "$CD/dev.env.yaml"; live; [[ $rc == 1 && -z "$(muts)" ]] && said 'public_dataset.workspace_ids of dev still lists it'; }
again() { # <phase> [VAR=value]...
  world; live "${@:2}"; local first=$rc p; said "stopped in phase $1"; p=$?
  live; [[ $first == 1 && $p == 0 && $rc == 0 && ! -e "$W/repo" && ! -e "$W/tenant" && ! -e "$W/vm" && ! -s "$W/dns" ]] && ! grep -q wsa "$W/objects"; ok "phase $1 fails: exit 1 there, the next run finishes" $?
}
t_left() { world; live STUB_LEFT=workspace_doc_gone; ((rc == 3)) && said 'NOT fully deleted, left: workspace_doc_gone=2'; }
# t_store <store=n> <shell line that puts it back once the hub rows are gone>
t_store() { world; live STUB_AFTER="$2"; ((rc == 3)) && said "NOT fully deleted, left:.* $1" && ! grep -q 'delete-verify' "$LOG"; }
left() { t_store "$@"; ok "re-count: $1 left: exit 3, the hub is not asked to journal a zero" $?; }
t_vm() { t_store 062_vm=1 'touch "$W/vm"'; }
red() { # <name> <check> <file> <sed>
  code; cp "$CODE/$3.func.sh" "$T/before"; sed -i "$4" "$CODE/$3.func.sh"
  if cmp -s "$CODE/$3.func.sh" "$T/before"; then fail "RED CONTROL $1: the plant changed nothing"
  elif "$2"; then fail "RED CONTROL $1: the check still passes"
  else pass "RED CONTROL $1: the check fails (rc=$rc, $(muts | wc -l) change(s), $(grep -c . "$LOG") call(s))"; fi
  code
}

# --- 1. the dry run ------------------------------------------------------------------
s_dry() {
  t_dry; ok "dry run: exit 0, no call that changes anything" $?
  want='050_files=1 050_tmp=1 051_edits=1 052_live=1 052_noncurrent=1 052_bucket=1 062_vm=1 025_dns=2 cnf_host=2 021_sites=0 repo=1 box_local=1 box_box-a=1'
  miss=""; for w in $want; do said "^INFO inventory $w\$" || miss+=" $w"; done
  [[ -z "$miss" ]] && said '^    messages 7$' && ! said 'tax_documents'; ok "dry run: every store is counted, the hub's tables too (missing:$miss)" $?
  [[ "$(find "$ST" -type f | sort)" == "$ST/dev-wsa.lock" ]]; ok "dry run: no record of the workspace stays on the box, only the lock" $?
  said 'has the delete_repo scope' && grep -q '^db prd sa-prd ' "$LOG" && ! grep -qE '^db (dev sa-prd|prd sa-dev)' "$LOG"; ok "dry run: gh's scope is shown; prd's hub is read as prd's own account" $?
}

# --- 2. the live run --------------------------------------------------------------------
s_live() {
  world; live
  order="$(muts | sed 's/ gs:.*//' | uniq | paste -sd,)"
  [[ $rc == 0 && "$order" == 'hub freeze,box box-a,box local,provision 062,rm,hub delete,provision 052,provision 025,sql host mark,cnf push,sql tenant_hosts,gh delete repos/fake-org/shop' ]]; ok "live: exit 0, every change in the spec's order" $?
  [[ "$(paste -sd' ' "$W/objects")" == 'gs://b-files/t/wsb/files/b#1 gs://b-docs/tree.json#1 gs://b-docs/.edits/a b.md/22222222-2222-4222-8222-222222222222.md#1 gs://b-ws-wsb/plan.md#1' &&
    "$(yq -r '.env.dns.mapped_tenants | join(",")' "$CD/dev.env.yaml")" == t1,wsb && "$(jq -c . "$T/var/062-gcp-workspace-vms/dev.workspace-vms.json")" == '{"wsb":"e2-small"}' ]]; ok "live: wsb and the shared files are whole" $?
  grep -q '^hub POST /v1/operator/workspaces/wsa/delete {"workspace_id":"wsa","confirm_workspace_id":"wsa","owner_go":""}$' "$LOG"; ok "live: the hub gets the workspace twice" $?
  [[ "$(jq -r .status "$ST/journal.jsonl" | paste -sd,)" == in_progress,verified_zero && "$(jq -r 'select(.status == "verified_zero") | "\(.tenant_id) \(.before.messages) \(.stores.repo)"' "$ST/journal.jsonl")" == 'wsa 7 0' ]] &&
    ! grep -qE 'a b\.md|fake-org' "$ST"/*; ok "live: the journal has the counts; no doc name or repository stays in the records" $?
  said 'RETAINED payment_checkouts 1' && said 'names lists' && said '1 Google Calendar'; ok "live: what is kept and what was not counted is said" $?
  live STUB_SLUG=; [[ $rc == 0 && -z "$(muts | grep -vE '^(hub delete|box|cnf push|sql)')" ]]; ok "live: a run after a finished one passes and erases nothing more" $?
  world; live DELETE_REPO=0 STUB_SLUG=
  [[ $rc == 0 && -e "$W/repo" ]] && ! grep -q '^gh ' "$LOG" && grep -q shop "$ST/dev-wsa.repos.json"; ok "DELETE_REPO=0: the repository and its record are kept" $?
  world; live BOX_CLEANUP=0; [[ $rc == 0 && -e "$W/desk-local" ]] && said 'WARN BOX_CLEANUP=0'; ok "BOX_CLEANUP=0: no box is touched, and that is said" $?
  world; run WDEL_BOXES="box-d box-a"; [[ $rc == 0 && "$(grep -c '^ssh ' "$LOG")" == 2 ]]; ok "WDEL_BOXES adds a box, each once" $?
}

# --- 3. refused before any call -----------------------------------------------------------
s_before() {
  t_protected; ok "protected: t1, csitea, system, the apex, any spelling: exit 2, no call, dry or live" $?
  t_go; ok "prd DRY_RUN=0 without OWNER_GO: refused, no call" $?
  no "the slug is not typed twice" TH_ISSUE=SPL-1
  no "another slug is typed the second time" TH_ISSUE=SPL-1 CONFIRM_TENANT_ID=wsb
  no "no issue key for the cnf commit" CONFIRM_TENANT_ID=wsa
  no "an OWNER_GO that is no message id" TH_ISSUE=SPL-1 CONFIRM_TENANT_ID=wsa OWNER_GO=yes
  no "no slug" TENANT_ID='a b' CONFIRM_TENANT_ID='a b' TH_ISSUE=SPL-1
  no "DRY_RUN is not 0 or 1" DRY_RUN=no
  no "DELETE_REPO is not 0 or 1" TH_ISSUE=SPL-1 CONFIRM_TENANT_ID=wsa DELETE_REPO=no
  world; mkdir -p "$ST"; exec {held}>"$ST/dev-wsa.lock"; flock -n "$held"
  live; [[ $rc == 1 ]] && none && said 'another run'; ok "refused, no call: another run holds the lock" $?
  exec {held}>&-
}

# --- 4. refused after the inventory ---------------------------------------------------------
s_refused() {
  stop "a live lane" '2 live lane' STUB_LANES=2
  stop "another workspace uses its role" 'custom role' STUB_ROLES=1
  stop "its repository is listed by another workspace of this environment" 'must not be erased' STUB_SHARED=dev
  t_vm_map; ok "refused, nothing changed: its VM is known to another box only" $?
  t_other; ok "refused, nothing changed: a prd workspace lists the repository of the dev one" $?
  t_unread; ok "refused, nothing changed: prd's hub cannot be read" $?
  stop "gh's login lacks delete_repo" 'no delete_repo scope' STUB_SCOPES=repo
  stop "a box that does not answer" 'not counted as 0: box_box-a$' STUB_SSH_BAD=box-a
  for s in "buckets describe:052_bucket" "instances list:062_vm" "record-sets:025_dns" "b-files:gcs"; do
    stop "${s#*:} cannot be read" "not counted as 0:.* ${s#*:}" STUB_GCLOUD_BAD="${s%:*}"
  done
  t_dataset; ok "refused, nothing changed: the public dataset still exports it" $?
  run; [[ $rc == 0 && -z "$(muts)" ]] && said 'a live run is refused: cnf public_dataset'; ok "the dry run says why a live run is refused, exit 0" $?
  world; run STUB_SSH_BAD=box-a; [[ $rc == 1 ]] && said 'not counted as 0: box_box-a$'; ok "a dry run that could not read a store is no complete inventory: exit 1" $?
  world; live STUB_HUB_BAD=delete-inventory STUB_HUB_CODE=403 STUB_HUB_ERR=protected_workspace; [[ $rc == 2 ]] && quiet; ok "the hub says protected: exit 2" $?
  world; rm -f "$W/tenant"; live; [[ $rc == 1 ]] && quiet && said "no workspace 'wsa'"; ok "a workspace that was never there: refused" $?
  world; live STUB_REPO_MOVES=1; [[ $rc == 1 && "$(muts)" == 'hub freeze' ]] && said 'changed since the inventory'; ok "a repository shared between the inventory and the freeze stops before anything is erased" $?
}

# --- 5. a failure in each phase, then the same command again ----------------------------------
s_again() {
  again "2 freeze" STUB_HUB_BAD=freeze
  again "3 private VM" STUB_APPLY_BAD=062
  again "5 hub rows" STUB_HUB_BAD=delete
  again "6 web address" STUB_APPLY_BAD=025
  again "7 repository" STUB_GH_BAD=1
  world; live STUB_GCLOUD_BAD="storage rm --all-versions"; first=$rc; said 'stopped in phase 4 files' && ! grep -q 'hub POST.*/delete ' "$LOG"; p=$?
  live; [[ $first == 3 && $p == 0 && $rc == 0 ]]; ok "phase 4 leaves files: exit 3 before the hub rows go, the next run finishes" $?
}

# --- 6. the re-count ------------------------------------------------------------------------------
s_recount() {
  t_left; ok "re-count: a hub table that is not empty: exit 3, the table named" $?
  [[ "$(jq -r .status "$ST/journal.jsonl" | tail -1)" == incomplete && -s "$ST/dev-wsa.repos.json" ]]; ok "re-count: journalled as incomplete, the records stay for the next run" $?
  left 050_files=1 'echo gs://b-files/t/wsa/files/z#1 >>"$W/objects"'
  left 052_bucket=1 'touch "$W/bucket/b-ws-wsa"'
  left 025_dns=1 'echo A >"$W/dns"'
  left box_box-a=1 'touch "$W/desk-box-a"'
  t_vm; ok "re-count: 062_vm=1 left: exit 3, the hub is not asked to journal a zero" $?
}

# --- 7. red controls: a guard taken out of a copy of the code ----------------------------------------
s_red() {
  M=spl-workspace-delete F=spl-workspace-delete-facts P=spl-workspace-delete-phases
  red "a dry run that goes on to phase 2" t_dry $M 's/if ((rc == 0 && dry == 0)); then/if ((rc == 0)); then/'
  red "no OWNER_GO check on prd" t_go $M '/^    spl_wdel_owner_go || return 1$/d'
  red "no protected check" t_protected $M '/spl_wdel_refuse_protected/d'
  red "a re-count that ignores the hub's leftovers" t_left $P 's/^  if ! jq -e .\.status == "verified_zero".*/  if false; then/'
  red "a re-count that ignores the other stores" t_vm $P 's/ || left+=.*/ || :; done/'
  red "the other environment is not asked who lists the repository" t_other $F '/^  spl_wdx_repo_other_env /d'
  red "an unreadable other environment passes" t_unread $F 's/^  do_spl_cloud_cnf && do_gcp_pin_account.*/&; true/'
  red "a VM another box made is not noticed" t_vm_map $M '/_spl_wdx_vm_known "$ws" ||/d'
  red "no public dataset check" t_dataset $M '/public_dataset.workspace_ids of/d'
}

for s in $WDEL_PART; do "$s"; done
exit $((fails > 0))
