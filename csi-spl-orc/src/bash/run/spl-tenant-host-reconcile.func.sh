#!/bin/bash
#------------------------------------------------------------------------------
# @description Provision / deprovision the tenant hosts the hub DB asks for
# @description (specs/024; run by .github/workflows/40_tenant-host-reconcile.yml
# @description on a schedule, the owner's standing go of 2026-09-19). Reads
# @description tenant_hosts (rdb 0015: a trigger queues every new tenant,
# @description a delete marks it removing) as the env SA, then in ONE pass:
# @description   pending / failed, already mapped -> CHECK only: custom domain
# @description                      + WUI probe (DNS, TLS, HTTP 200) -> ready
# @description                      / failed, no terraform (dispatch c7b6e8db:
# @description                      ws-c sat pending for a week)
# @description   pending / failed, already mapped, its apply never finished
# @description                      (SPL-5008, one read: no custom domain, or
# @description                      host / ownership not active) -> an add: the
# @description                      apply, with the cnf already declaring it
# @description   pending / failed, not mapped -> add to env.dns.mapped_tenants
# @description                      + steps.052 workspaces (its Docs bucket)
# @description   removing         -> drop from both
# @description   (a tenant whose billing_status is unpaid, or that is
# @description   suspended or archived, is left pending: never provisioned)
# @description   pending / failed, a new hidden slug with no placeholder in the
# @description                      private overlay -> WAIT (spec 158 10.5): no
# @description                      edit, no apply, the run stays green; stays
# @description                      pending with detail saying what it waits
# @description                      for; past HOST_WAIT_LIMIT -> failed (red)
# @description   pending / failed, a slug the public cnf names under a tenant
# @description                      key (spl_thr_cnf_names: public) that is not
# @description                      mapped yet -> PENDING PROVISION (SPL-8460):
# @description                      no edit, no apply, stays pending with the
# @description                      provision command in detail, never failed
# @description                      past HOST_WAIT_LIMIT, the run stays green
# @description   pending / failed, a placeholder the master box reserved (H5,
# @description                      do_spl_tenant_host_reserve) under
# @description                      HOST_RESERVE_HOLD minutes ago -> WAIT, so
# @description                      every box has pulled it first
# @description render 052 + 019 + 025, push that cnf change to the trunk from a
# @description throwaway worktree BEFORE the apply (a run that dies mid-apply
# @description leaves trunk declaring the host, and the next run completes it),
# @description plan with the destroy gate (only the removing tenants'
# @description addresses), provision, then per added tenant: custom domain
# @description wait + WUI probe -> ready (or failed + detail, retried next run);
# @description removed tenants -> removed. A host that turns ready is announced
# @description (spl_th_notify_ready). Nothing open: exits 0 before terraform.
# @description First, every run checks that each tenant with a WUI entry point
# @description in cnf (steps.052 workspaces, the enabled demo workspace) is in
# @description env.dns.mapped_tenants, and FAILS naming the missing one.
# @description Prints `open=<n>` and `apply=<n>` (the rows that need terraform)
# @description on stdout and to GITHUB_OUTPUT when set (also `pushed=1`).
# @description DRY_RUN=1 (default): list what it would do, touch nothing.
# @param ENV - dev or prd
# @param DRY_RUN (optional) - 1 (default) or 0
# @param CHECK_ONLY (optional) - 1: only the mapped rows are checked and
# @param   recorded; an unmapped or removing row is listed, never applied
# @param CNF_PUSH (optional) - 1 (default): push the cnf change to the trunk
# @param   (spl_th_cnf_push). 0: leave it uncommitted in the tree, loudly
# @param HOST_WAIT_LIMIT (optional) - minutes a wait row may wait since its
# @param   requested_at, default 30; past it the row is marked failed with its
# @param   reason and the run fails (the master box's cron is not working)
# @param HOST_RESERVE_HOLD (optional) - minutes a reserved placeholder waits
# @param   before its add, default 5 (the other boxes' pull cron runs every 2)
# @param CNF_GIT_BRANCH (optional) - trunk branch, default master
# @param TH_ISSUE (optional) - the issue key the cnf commit cites in its subject
# @param   scope, 'cnf(024, SPL-123): ...' (SPL-5875: the pre-push part
# @param   commit-links refuses a keyless one); needed with DRY_RUN=0 when a row
# @param   needs the apply and CNF_PUSH=1, else FATAL before any change; its
# @param   prefix must be cnf env.hub.commit_issue_prefix (SPL-5895).
# @param   Workflow 40 passes cnf env.hub.tenant_host_issue (a standing issue)
# @example ENV=dev ./run -a do_spl_tenant_host_reconcile
# @example ENV=prd DRY_RUN=0 CHECK_ONLY=1 ./run -a do_spl_tenant_host_reconcile
# @example ENV=dev DRY_RUN=0 TH_ISSUE=SPL-123 ./run -a do_spl_tenant_host_reconcile
#------------------------------------------------------------------------------
do_spl_tenant_host_reconcile() {
  do_require_bin yq psql flock || return 1
  # SPL-5015: in Actions the overlay's slugs are masked before any line
  spl_th_ci_mask "" || return 1
  do_spl_cloud_cnf || return 1
  local dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local cnf
  cnf="$(spl_th_cnf_file)" || return 1
  spl_th_entry_check "$cnf" || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1

  local rows
  rows="$(spl_via_proxy _spl_th_open_rows)" || { do_log "FATAL cannot read tenant_hosts in $ENV"; return 1; }
  # ... and each open row's new hidden slug, before the first line names it
  local -a row_ids=()
  mapfile -t row_ids < <(awk '$1 == "row" { print $2 }' <<<"$rows")
  spl_th_ci_mask "$cnf" "${row_ids[@]}" || return 1
  local -a add=() chk=() del=() held=()
  local -a off=() wait=() prov=()
  local named=
  local -A wait_age=()
  local tag t st bill act age
  # only `row <tenant> <status> <billing> <on|off|gone> <age s>` lines: the proxy
  # start logs to stdout too, and a log line must never read as a tenant
  while read -r tag t st bill act age; do
    [[ "$tag" == row && -n "$t" ]] || continue
    spl_th_valid_slug "$t" 2>/dev/null || { do_log "WARN skipping invalid tenant id '$t'"; continue; }
    if [[ "$st" == removing ]]; then del+=("$t")
    # no tenants row (deleted): never an add, its host comes down (SPL-1811,
    # seed-search on dev: a failed row of a deleted tenant read as an add)
    elif [[ "$act" == gone ]]; then
      do_log "WARN $t is $st but has no tenants row (deleted): removing its host, never adding it"
      del+=("$t")
    elif [[ "$act" == off ]]; then off+=("$t")
    elif [[ "$bill" == unpaid ]]; then held+=("$t")
    elif spl_th_is_apex "$cnf" "$t"; then chk+=("$t")
    elif spl_th_pending_provision "$cnf" "$t"; then prov+=("$t")
    elif spl_th_waits "$cnf" "$t" >/dev/null; then wait+=("$t"); wait_age[$t]="$age"
    elif ! spl_th_cnf_has "$cnf" "$t" || spl_th_apply_unfinished "$t"; then add+=("$t")
    else chk+=("$t"); fi
  done <<<"$rows"
  local open=$(( ${#add[@]} + ${#chk[@]} + ${#del[@]} + ${#wait[@]} + ${#prov[@]} )) apply=$(( ${#add[@]} + ${#del[@]} ))
  [[ "${CHECK_ONLY:-0}" == 1 ]] && apply=0
  spl_th_output open "$open"; spl_th_output apply "$apply"
  (( ${#held[@]} )) && do_log "INFO left pending (billing unpaid): ${held[*]}"
  (( ${#off[@]} )) && do_log "INFO left pending (tenant suspended or archived): ${off[*]}"
  if (( open == 0 )); then
    do_log "OK nothing to reconcile in $ENV"
    return 0
  fi
  do_log "INFO $ENV reconcile: check [${chk[*]}] add [${add[*]}] remove [${del[*]}] wait [${wait[*]}] pending-provision [${prov[*]}]${CHECK_ONLY:+ CHECK_ONLY=$CHECK_ONLY}"
  if (( dry )); then
    (( apply )) && spl_th_issue_dry
    do_log "OK DRY_RUN nothing was touched. Re-run with DRY_RUN=0 to apply."
    return 0
  fi
  (( apply )) && { spl_th_issue_ok || return 1; }

  local fails=0
  for t in "${chk[@]}"; do spl_th_finish "$t" || fails=$((fails + 1)); done
  [[ "${CHECK_ONLY:-0}" == 1 ]] || spl_th_wait_mark "$cnf" || return 1
  [[ "${CHECK_ONLY:-0}" == 1 ]] || spl_th_prov_mark
  if (( apply )); then
    spl_th_reconcile_apply "$cnf" || return 1
  elif (( ${#add[@]} + ${#del[@]} )); then
    do_log "INFO CHECK_ONLY: add [${add[*]}] remove [${del[*]}] left for a full run"
  fi
  (( fails == 0 )) || { do_log "FATAL $fails tenant host(s) not ready in $ENV (tenant_hosts.status = failed, retried next run)"; return 1; }
  do_log "OK $ENV tenant hosts reconciled: check [${chk[*]}] add [${add[*]}] remove [${del[*]}] wait [${wait[*]}] pending-provision [${prov[*]}]"
}

# spl_th_pending_provision <cnf> <tenant> (SPL-8460) -> 0 when the row is a
# slug the public cnf names under a tenant key (spl_thr_cnf_names, the list
# the master box's reserve skips) that is neither mapped nor a 052 docs
# bucket, and would otherwise be a new hidden one. Such a row has no
# placeholder and gets none: it waited, then failed every scheduled run
# past HOST_WAIT_LIMIT, though only a person can provision it (public,
# TENANT_VISIBLE=1). The names are read once per run into the caller's
# `named`; a cnf that does not read WARNs once and the row waits as before.
spl_th_pending_provision() {
  { spl_th_cnf_has "$1" "$2" || spl_th_docs_has "$1" "$2"; } && return 1
  spl_th_new_hidden "$2" || return 1
  if [[ -z "$named" ]]; then
    if named="$(spl_thr_cnf_names "${1%/*}")"; then named=$'\n'"$named"$'\n'
    else named=-; do_log "WARN the cnf names do not read (${1%/*}): a row the cnf names waits as a hidden one"; fi
  fi
  [[ "$named" == *$'\n'"$2"$'\n'* ]]
}

# spl_th_prov_mark: each of the caller's prov rows stays pending, with the
# command that provisions it in detail; never failed, whatever its age
spl_th_prov_mark() {
  local t
  (( ${#prov[@]} )) || return 0
  do_log "INFO $ENV pending provision (named in the public cnf, not mapped, never failed by HOST_WAIT_LIMIT): ${prov[*]}"
  for t in "${prov[@]}"; do
    spl_th_mark_one "$t" pending "pending provision: the public cnf names it, it is not mapped; a person provisions it: cd csi-spl-orc && ENV=$ENV TENANT_ID=$t TENANT_VISIBLE=1 DRY_RUN=0 TH_ISSUE=<issue key> ./run -a do_spl_tenant_host_provision" || :
  done
}

# spl_th_waits <cnf> <tenant> -> 0 and the reason on stdout when the row
# cannot proceed this run and must wait (spec 158 10.5, M18), one of:
#   - a new hidden slug that the cnf does not list and the private overlay
#     has no placeholder for. Its placeholder is made on the overlay's master
#     box (do_spl_tenant_host_reserve); until then an add would FATAL (in CI)
#     and hold up every other row of the run.
#   - (H5) a placeholder that box reserved less than HOST_RESERVE_HOLD minutes
#     ago (its overlay line's `# reserved <ts>`): every other box pulls the
#     overlay on a cron, and a cnf that names the placeholder before a box has
#     it FATALs there (M27). A line with no reservation (added by hand) is
#     never held.
spl_th_waits() {
  { spl_th_cnf_has "$1" "$2" || spl_th_docs_has "$1" "$2"; } && return 1
  if spl_th_new_hidden "$2"; then
    echo "no placeholder in the private overlay yet (made on the overlay master box ${SPL_PRIVATE_MASTER_BOX:-sat}, or TENANT_VISIBLE=1)"
    return 0
  fi
  spl_th_reserve_held "$2"
}

# spl_th_reserve_held <tenant> -> 0 and the reason on stdout while the
# tenant's overlay placeholder is younger than HOST_RESERVE_HOLD minutes
# (default 5: two runs of the every-2-minute pull cron on the other boxes).
# A reservation stamp that does not parse reads as held: a FATAL on every
# box is worse than one more wait, and HOST_WAIT_LIMIT still ends it.
spl_th_reserve_held() {
  local hold="${HOST_RESERVE_HOLD:-5}" ts at now tok
  [[ "$hold" =~ ^[0-9]+$ ]] || { echo "HOST_RESERVE_HOLD must be whole minutes, got '$hold'"; return 0; }
  spl_th_private_lib || return 1
  [[ -s "$(spl_private_cnf_path)" ]] || return 1
  ts="$(spl_private_reserved_at "$1" 2>/dev/null)" || return 1
  [[ -n "$ts" ]] || return 1
  tok="$(spl_private_token "$1" 2>/dev/null)"
  now="$(date -u +%s)"
  at="$(date -u -d "$ts" +%s 2>/dev/null)" || { echo "$tok reserved at an unreadable time '$ts': held"; return 0; }
  (( now - at < hold * 60 )) || return 1
  echo "$tok reserved $ts, held $hold min so every box has pulled it ($(( (now - at) / 60 )) of $hold min)"
}

# spl_th_wait_mark <cnf>: each of the caller's wait rows stays pending with
# what it waits for in detail; one past HOST_WAIT_LIMIT minutes (default 30)
# since its requested_at is marked failed with that reason and counts in the
# caller's fails. An age that is not a number reads as 0.
spl_th_wait_mark() {
  local cnf="$1" lim="${HOST_WAIT_LIMIT:-30}" t why a
  [[ "$lim" =~ ^[0-9]+$ ]] || { do_log "FATAL HOST_WAIT_LIMIT must be whole minutes, got '$lim'"; return 1; }
  for t in "${wait[@]}"; do
    why="$(spl_th_waits "$cnf" "$t")"
    a="${wait_age[$t]:-0}"; [[ "$a" =~ ^[0-9]+$ ]] || a=0
    if (( a >= lim * 60 )); then
      spl_th_mark_one "$t" failed "waited $((a / 60)) min, past HOST_WAIT_LIMIT=$lim min: $why"
      fails=$((fails + 1))
    else
      spl_th_mark_one "$t" pending "waits ($((a / 60)) of $lim min): $why"
    fi
  done
}

# spl_th_apply_unfinished <tenant> (SPL-5008) -> 0 when a mapped tenant's apply
# never finished, read once from Firebase: the cnf is pushed BEFORE the apply,
# so a refused or dead apply leaves a mapped host with no custom domain, or (a
# run that died before 025) one whose host or ownership is not active. Such a
# row waited out the cert timeout on every run and never healed. A live host
# stays check-only (dispatch c7b6e8db), and an unreadable state is no proof of
# anything: it gets the check, which reports it.
spl_th_apply_unfinished() {
  local state
  state="$( (DOMAIN="$1.$SPL_FQDN" DOMAIN_READ_ONCE=1 do_spl_wait_for_firebase_domain) 2>/dev/null | sed -n 's/^DOMAIN_STATE //p' | tail -1)"
  case "$state" in
    "HOST_ACTIVE OWNERSHIP_ACTIVE "*) return 1 ;;
    absent | HOST_*) ;;
    *) do_log "WARN $(spl_th_mask "$1"): custom domain state unreadable, checked only"; return 1 ;;
  esac
  do_log "WARN $(spl_th_mask "$1") is mapped but its apply never finished (custom domain: $state): back to the apply"
  return 0
}

# spl_th_reconcile_apply <cnf>: the caller's add / del through cnf, the trunk,
# terraform and the finish; adds to the caller's fails.
spl_th_reconcile_apply() {
  local cnf="$1" t
  spl_th_lock || return 1
  # a row back from spl_th_apply_unfinished is mapped already: no cnf edit, which
  # would read a mapped public slug as a new hidden workspace
  for t in "${add[@]}"; do spl_th_cnf_has "$cnf" "$t" || spl_th_tenant_set "$cnf" add "$t" || return 1; done
  for t in "${del[@]}"; do spl_th_tenant_set "$cnf" del "$t" || return 1; done
  spl_th_render || return 1
  spl_th_cnf_publish 024 "$ENV tenant hosts${add[*]:+ +${add[*]}}${del[*]:+ -${del[*]}} (do_spl_tenant_host_reconcile)" || {
    spl_th_mark_failed "cnf push to the trunk failed"
    return 1
  }
  if ! spl_th_apply "$(spl_th_destroy_allow "${del[@]}")"; then
    spl_th_mark_failed "plan / apply refused or failed"
    return 1
  fi
  for t in "${del[@]}"; do spl_th_mark_one "$t" removed ""; done
  for t in "${add[@]}"; do spl_th_finish "$t" || fails=$((fails + 1)); done
}

# spl_th_mark_failed <detail>: the caller's add rows -> failed; its del rows
# keep their intent -> removing, the failure in detail (SPL-1811: a failed
# push turned seed-search's removing row into a failed one, which the next
# run read as an add)
spl_th_mark_failed() {
  local t
  for t in "${add[@]}"; do spl_th_mark_one "$t" failed "$1"; done
  for t in "${del[@]}"; do spl_th_mark_one "$t" removing "$1"; done
}

# spl_th_output <key> <value>: key=value on stdout and to GITHUB_OUTPUT
spl_th_output() {
  printf '%s=%s\n' "$1" "$2"
  [[ -n "${GITHUB_OUTPUT:-}" ]] && printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
  return 0
}

_spl_th_open_rows() {
  PGOPTIONS='-c default_transaction_read_only=on' spl_pg_env "$SPL_PROXY_DSN" \
    psql -X -q -At -F ' ' -v ON_ERROR_STOP=1 <<'SQL'
BEGIN TRANSACTION READ ONLY;
SET LOCAL app.rls_scope = 'operator';
SELECT 'row', h.tenant_id, h.status, coalesce(t.billing_status, '-'),
       CASE WHEN t.tenant_id IS NULL THEN 'gone'
            WHEN t.suspended_at IS NOT NULL OR t.archived_at IS NOT NULL THEN 'off' ELSE 'on' END,
       floor(extract(epoch FROM now() - h.requested_at))::bigint
  FROM tenant_hosts h LEFT JOIN tenants t USING (tenant_id)
 WHERE h.status IN ('pending', 'failed', 'removing')
 ORDER BY h.requested_at, h.tenant_id;
ROLLBACK;
SQL
}

# spl_th_entry_check <env cnf file> (dispatch c7b6e8db, option 6): every
# tenant the WUI has an entry point for, as cnf states it (all.env.yaml merged
# under the env file): the steps.052 workspaces and, while env.demo is
# enabled, env.demo.workspace, must be in env.dns.mapped_tenants (the apex
# tenant excepted) wherever steps.019 wui_tenant_hosts is on. demo sat out of
# the list for 2 days while its WUI sent visitors to demo.<fqdn>.
spl_th_entry_check() {
  local f="$1" all out
  all="$(dirname "$f")/all.env.yaml"
  [[ -f "$all" ]] || { do_log "FATAL no $all next to $f"; return 1; }
  out="$(yq eval-all '. as $i ireduce ({}; . * $i) | .env as $e
    | select($e.steps."019-firebase-static-site".wui_tenant_hosts == true)
    | ($e.steps."052-gcs-workspace-docs".workspaces // []) as $docs
    | ([$e.demo | select(.enabled == true) | .workspace]) as $demo
    | (($docs + $demo) - ($e.dns.mapped_tenants // [])) - [$e.steps."019-firebase-static-site".wui_default_tenant]
    | unique | .[]' "$all" "$f")" ||
    { do_log "FATAL cannot read the WUI entry points of $f"; return 1; }
  [[ -z "$out" ]] && return 0
  do_log "FATAL WUI entry point(s) not in env.dns.mapped_tenants of $f: $(tr '\n' ' ' <<<"$out")- map each with ENV=$ENV TENANT_ID=<id> DRY_RUN=0 ./run -a do_spl_tenant_host_provision"
  return 1
}

# spl_th_issue_ok (SPL-5875): a run that commits the cnf (CNF_PUSH=1) needs
# TH_ISSUE, the issue key its commit subject cites: the pre-push part
# commit-links (SPL-4789) and workflow 25 refuse a commit that names none.
# Called before the cnf edit, so a missing key changes nothing. SPL-5895: the
# key's prefix is the one commit-links reads (COMMIT_LINKS_PREFIX, else cnf
# env.hub.commit_issue_prefix), so a wrong prefix stops here, not at the push.
spl_th_issue_ok() {
  [[ "${CNF_PUSH:-1}" == 1 ]] || return 0
  local prefix
  prefix="$(spl_th_issue_prefix)" ||
    { do_log "FATAL no issue key prefix for TH_ISSUE: set cnf env.hub.commit_issue_prefix or COMMIT_LINKS_PREFIX (got '$prefix'). Nothing was changed"; return 1; }
  spl_th_issue_valid "$prefix" && return 0
  do_log "FATAL TH_ISSUE must be the $prefix-<n> issue key the cnf commit cites (e.g. $prefix-123), got '${TH_ISSUE:-}': the pre-push part commit-links refuses a commit with none. Nothing was changed"
  return 1
}

# spl_th_issue_prefix -> the issue key prefix commit-links checks against;
# non-zero when it is not a valid prefix
spl_th_issue_prefix() {
  local p="${COMMIT_LINKS_PREFIX:-$(_spl_cl_cnf "$APP_PATH" commit_issue_prefix)}"
  echo "$p"
  [[ "$p" =~ ^[A-Z][A-Z0-9]{0,9}$ ]]
}

# spl_th_issue_valid <prefix>: TH_ISSUE is a <prefix>-<n> key
spl_th_issue_valid() {
  [[ "${TH_ISSUE:-}" =~ ^$1-[1-9][0-9]{0,8}$ ]]
}

# spl_th_issue_dry: the dry run's line when a real run would lack TH_ISSUE
spl_th_issue_dry() {
  [[ "${CNF_PUSH:-1}" == 1 ]] || return 0
  local prefix
  prefix="$(spl_th_issue_prefix)" && spl_th_issue_valid "$prefix" && return 0
  do_log "WARN DRY_RUN a DRY_RUN=0 run needs TH_ISSUE=<issue key> (e.g. ${prefix:-SPL}-123, the cnf env.hub.commit_issue_prefix): its cnf commit cites it, and without it the run stops before any change"
}

# spl_th_cnf_publish <area> <text>: spl_th_cnf_push of the subject
# 'cnf(<area>, $TH_ISSUE): <text>', or with CNF_PUSH=0 a loud warning that the
# trunk does not declare the hosts the apply is about to make.
spl_th_cnf_publish() {
  local m
  m="$(spl_th_mask "cnf($1, ${TH_ISSUE:-}): $2")" || return 1
  [[ "${CNF_PUSH:-1}" == 1 ]] && { spl_th_cnf_push "$m"; return; }
  do_log "WARN CNF_PUSH=0: the cnf edit stays UNCOMMITTED in $APP_PATH and the trunk does not declare it; the next render from trunk drops it"
}

# spl_th_cnf_paths: the env's cnf file and the files rendered from it
spl_th_cnf_paths() {
  printf '%s\n' "$SPL_ORG_APP-cnf/$SPL_ORG_APP/$ENV.env.yaml" "$SPL_ORG_APP-cnf/$SPL_ORG_APP/$ENV.env.json" \
    "$SPL_ORG_APP-cnf/$SPL_ORG_APP/$ENV/tf/019-firebase-static-site.vars.tfvars" \
    "$SPL_ORG_APP-cnf/$SPL_ORG_APP/$ENV/tf/025-gcp-dns-zone.vars.tfvars" \
    "$SPL_ORG_APP-cnf/$SPL_ORG_APP/$ENV/tf/052-gcs-workspace-docs.vars.tfvars"
}

# (th_msg, never msg: do_log assigns a global msg, which bash's dynamic scope
# lets overwrite a caller's local - the dev demo cnf commit 2691e80d carried a
# log line as its message.)
# spl_th_cnf_push <message> -> lands this run's edit of the env's cnf +
# rendered files on the trunk, and fails loudly (non-zero) when it cannot.
# The tree the tf-runner mounts keeps the edit (the apply needs it) and is
# never committed in: the edit is replayed onto origin/<br> in a THROWAWAY
# worktree (_spl_th_wt_apply), committed as the identity the trunk's
# own cnf history carries (no literal in the tree, no AI trailer), pushed,
# rebased + retried on a race. Landed is read from merge-base, never the push
# text. A local commit of those paths that the trunk lacks is refused (the
# ws-d hour). Afterwards the tree is brought onto the trunk
# (spl_th_root_sync). Sets SPL_TH_PUSHED to the landed sha.
spl_th_cnf_push() {
  local th_msg="$1" br="${CNF_GIT_BRANCH:-master}" root tmp rc agent
  root="$(git -C "$APP_PATH" rev-parse --show-toplevel)" || return 1
  local -a paths; mapfile -t paths < <(spl_th_cnf_paths)
  git -C "$root" fetch -q origin "$br" || { do_log "FATAL CNF push: cannot fetch origin/$br"; return 1; }
  local ahead
  ahead="$(git -C "$root" log --format='%h %s' "origin/$br..HEAD" -- "${paths[@]}")"
  [[ -z "$ahead" ]] || { do_log "FATAL CNF push: $root has local commit(s) of the $ENV cnf that origin/$br lacks - push or drop them first: $(tr '\n' ';' <<<"$ahead")"; return 1; }
  if git -C "$root" diff --quiet "origin/$br" -- "${paths[@]}"; then
    do_log "INFO cnf already equals origin/$br: nothing to push"; return 0
  fi
  agent="$(spl_th_push_agent "$root")" || return 1
  # next to the checkout, on its filesystem: under /tmp the pre-push gate's
  # pnpm install picks /tmp/.pnpm-store, owned by another user (EACCES, the
  # wui part red on all 5 tries, dev demo 2026-10-07)
  tmp="$(mktemp -d -p "${SPL_TH_WT_DIR:-$(dirname "$root")}" ".${root##*/}-cnf-push.XXXXXX")" || return 1
  git -C "$root" diff --binary HEAD -- "${paths[@]:1}" >"$tmp/render.patch" || { rm -rf "$tmp"; return 1; }
  git -C "$root" worktree add -q --detach "$tmp/wt" "origin/$br" 2>"$tmp/err" ||
    { do_log "FATAL CNF push: cannot add a throwaway worktree: $(cat "$tmp/err")"; rm -rf "$tmp"; return 1; }
  do_log "INFO cnf push from the throwaway worktree $tmp/wt (origin/$br)"
  _spl_th_push_in "$tmp" "$br" "$th_msg" "$root" "$agent"; rc=$?
  spl_wt_drop "$root" "$tmp/wt"
  rm -rf "$tmp"
  (( rc == 0 )) || return "$rc"
  spl_th_root_sync "$root" "$br" "${paths[@]}"
  return 0
}

# spl_th_push_agent <root> -> the agent id the trunk push runs as: AGENT_ID,
# else SPOOL_AGENT_ID. The throwaway worktree is detached, so the pre-push
# hook's developer-guide check would fall back to $USER and refuse an
# operator run (SPL-1811); an ack is never recorded as the human user. With a
# pre-push hook installed and no id this FAILS; with no hook (CI) it prints
# nothing and the push goes as before.
spl_th_push_agent() {
  local id="${AGENT_ID:-${SPOOL_AGENT_ID:-}}" hook
  [[ -n "$id" ]] && { printf '%s\n' "$id"; return 0; }
  hook="$(git -C "$1" rev-parse --path-format=absolute --git-path hooks/pre-push 2>/dev/null)"
  [[ -x "$hook" ]] || return 0
  do_log "FATAL CNF push: no AGENT_ID (the pre-push hook $hook checks the pushing agent's developer-guide ack) - re-run with AGENT_ID=<your agent id>" >&2
  return 1
}

# spl_th_cnf_note: the release note of the cnf commit, the six trailers of
# csi-spl-doc/doc/help/release-notes.md as its LAST paragraph, fixed text (no
# tenant slug: the row is public). Without it workflow 10's release-note job
# went red on every reconcile push (222f6efe9, SPL-6500).
spl_th_cnf_note() {
  cat <<NOTE
Lay-What: The list of workspace addresses the platform serves in ${ENV} changed.
Lay-How: The automatic host check wrote the added or removed addresses into the settings file.
Lay-Why: A workspace was set up or removed, and its own address has to follow it.
Tech-What: csi-spl-cnf ${ENV} mapped_tenants and the rendered tfvars of steps 019, 025 and 052 (spec 024).
Tech-How: Written and pushed by the tenant host actions (reconcile or provision) from a throwaway worktree.
Tech-Why: A tenant host was added or removed; the cnf is the source the terraform steps render from.
NOTE
}

# _spl_th_push_in <tmp> <br> <message> <root> [agent]: commit + push from
# <tmp>/wt as AGENT_ID=<agent>, up to 5 tries; the push's own output is shown
# when the last one fails. <message> is the subject; the body is, for a removal,
# the "Undoes: <sha>" lines (_spl_th_undoes), then the release note
# (spl_th_cnf_note); the log line names the subject only.
_spl_th_push_in() {
  local tmp="$1" br="$2" th_msg="$3" root="$4" agent="${5:-}" wt="$1/wt" name email i undoes=""
  local -a penv=(env)
  [[ -n "$agent" ]] && penv+=("AGENT_ID=$agent")
  name="$(git -C "$wt" log -1 --no-mailmap --format=%an -- "$SPL_ORG_APP-cnf")"
  email="$(git -C "$wt" log -1 --no-mailmap --format=%ae -- "$SPL_ORG_APP-cnf")"
  [[ -n "$name" && -n "$email" && "$email" != *noreply* ]] || { do_log "FATAL CNF push: cannot read the cnf author from the history"; return 1; }
  local -a id=(-c "user.name=$name" -c "user.email=$email")
  for i in 1 2 3 4 5; do
    git -C "$wt" reset -q --hard "origin/$br" || return 1
    _spl_th_wt_apply "$tmp" "$root" || return 1
    if git -C "$wt" diff --cached --quiet; then
      do_log "OK cnf already on origin/$br: nothing to push"; return 0
    fi
    (( i > 1 )) || undoes="$(_spl_th_undoes "$wt")"
    git -C "$wt" "${id[@]}" commit -q -m "$th_msg" ${undoes:+-m "$undoes"} -m "$(spl_th_cnf_note)" || { do_log "FATAL CNF push: commit failed"; return 1; }
    "${penv[@]}" git -C "$wt" push origin "HEAD:$br" >"$tmp/push.out" 2>&1
    git -C "$wt" fetch -q origin "$br"
    if git -C "$wt" merge-base --is-ancestor HEAD "origin/$br"; then
      SPL_TH_PUSHED="$(git -C "$wt" rev-parse HEAD)"
      do_log "OK cnf pushed: ${SPL_TH_PUSHED:0:9} $th_msg"
      spl_th_output pushed 1 >/dev/null
      return 0
    fi
    do_log "INFO push $i did not land on $br ($(grep -E 'rejected|error|FATAL' "$tmp/push.out" | tail -2 | tr '\n' ' ')); retrying"
    sleep $((i * ${SPL_TH_PUSH_BACKOFF:-3}))
  done
  do_log "FATAL CNF push: the $ENV cnf commit did not land on $br after 5 tries (the edit is still uncommitted in $root): $(tail -5 "$tmp/push.out" | tr '\n' ' ')"
  return 1
}

# _spl_th_undoes <wt> -> one "Undoes: <full sha>" line per commit that added a
# host <wt>'s edit takes out of its HEAD, to mapped_tenants or to the 052 list
# (SPL-8978). Taking out a workspace made a few commits ago sets the cnf files
# back to what they held before it, which the pre-push part stale-tree refuses
# unless the body names the undone commit. An add prints nothing. An add commit
# that cannot be found is one WARN (stderr), no line: the push goes on.
_spl_th_undoes() {
  local wt="$1" y q t sha head work out="" miss=""
  read -r y < <(spl_th_cnf_paths)
  for q in '.env.dns.mapped_tenants' '.env.steps."052-gcs-workspace-docs".workspaces'; do
    head="$(_spl_th_list_at "$wt" HEAD "$y" "$q")" && work="$(yq -r "($q // [])[]" "$wt/$y")" || { miss+=" (unread list)"; continue; }
    for t in $head; do
      grep -qxF -- "$t" <<<"$work" && continue
      if sha="$(_spl_th_add_commit "$wt" "$y" "$q" "$t")"; then out+="Undoes: $sha"$'\n'; elif [[ "$miss " != *" $t "* ]]; then miss+=" $t"; fi
    done
  done
  [[ -z "$miss" ]] || do_log "WARN $(spl_th_mask "CNF push: no commit found that added:$miss; the commit gets no Undoes line for it, and the pre-push part stale-tree may refuse it")" >&2
  [[ -z "$out" ]] || sort -u <<<"${out%$'\n'}"
}

# _spl_th_add_commit <wt> <yaml> <yq path> <host> -> the newest commit of HEAD's
# history whose <yaml> lists <host> while its parent's does not. Read from the
# file's content, never the subject; -G only narrows the walk to commits with
# <host> on a changed line. rc 1: none, or unreadable (the first commit of a
# shallow clone has no parent to compare with).
_spl_th_add_commit() {
  local wt="$1" y="$2" q="$3" t="$4" shas c l
  shas="$(git -C "$wt" log --format=%H -G"(^|[^a-z0-9-])$t([^a-z0-9-]|\$)" HEAD -- "$y" 2>/dev/null)" || return 1
  for c in $shas; do
    l="$(_spl_th_list_at "$wt" "$c" "$y" "$q")" || return 1
    grep -qxF -- "$t" <<<"$l" || continue
    if git -C "$wt" rev-parse -q --verify "$c^" >/dev/null 2>&1; then
      l="$(_spl_th_list_at "$wt" "$c^" "$y" "$q")" || return 1
      grep -qxF -- "$t" <<<"$l" && continue
    elif [[ "$(git -C "$wt" rev-parse --is-shallow-repository)" != false ]]; then return 1
    fi
    printf '%s\n' "$c"; return 0
  done
  return 1
}

# _spl_th_list_at <wt> <rev> <yaml> <yq path> -> the list in <yaml> at <rev>,
# one per line; nothing when <rev> has no such file; non-zero when unreadable
_spl_th_list_at() {
  local f
  f="$(git -C "$1" ls-tree --name-only "$2" -- "$3" 2>/dev/null)" || return 1
  [[ -n "$f" ]] || return 0
  f="$(git -C "$1" show "$2:$3" 2>/dev/null)" || return 1
  yq -r "($4 // [])[]" <<<"$f" 2>/dev/null
}

# _spl_th_wt_apply <tmp> <root>: in <tmp>/wt, at origin/<br>: the env yaml
# gets the same mapped_tenants and 052 workspaces adds / dels the root tree has
# against its HEAD (spl_th_cnf_set, so a tenant the trunk gained meanwhile is
# kept and nobody else's uncommitted line rides along); the rendered files are
# root's when BOTH render inputs, the env yaml and all.env.yaml, are now
# byte-equal, else root's render diff applied 3-way. (With only the env yaml
# compared, a trunk whose all.env.yaml had moved got root's older json: the
# pre-push gate refused it as a stale render, SPL-10047.) A conflict FAILS:
# render again from an up-to-date checkout.
_spl_th_wt_apply() {
  local tmp="$1" root="$2" wt="$1/wt" y all="$SPL_ORG_APP-cnf/$SPL_ORG_APP/all.env.yaml"
  local -a paths; mapfile -t paths < <(spl_th_cnf_paths)
  y="${paths[0]}"
  _spl_th_wt_replay "$root" "$wt" "$y" mapped '.env.dns.mapped_tenants' || return 1
  _spl_th_wt_replay "$root" "$wt" "$y" docs '.env.steps."052-gcs-workspace-docs".workspaces' || return 1
  if cmp -s "$wt/$y" "$root/$y" && { [[ ! -e "$wt/$all" && ! -e "$root/$all" ]] || cmp -s "$wt/$all" "$root/$all"; }; then
    for t in "${paths[@]:1}"; do [[ -f "$root/$t" ]] && cp "$root/$t" "$wt/$t"; done
  elif [[ -s "$tmp/render.patch" ]]; then
    git -C "$wt" apply --3way "$tmp/render.patch" 2>"$tmp/err" ||
      { do_log "FATAL CNF push: the $ENV render does not apply onto origin/$br (render again from an up-to-date checkout): $(tr '\n' ' ' <"$tmp/err")"; return 1; }
  fi
  git -C "$wt" add -- "${paths[@]}"
}

# _spl_th_wt_replay <root> <wt> <yaml> <mapped|docs> <yq path>: one list's
# adds / dels of root's tree against its HEAD, applied onto <wt>'s yaml
_spl_th_wt_replay() {
  local root="$1" wt="$2" y="$3" which="$4" q="$5" head work t
  head=" $(git -C "$root" show "HEAD:$y" 2>/dev/null | yq -r "($q // [])[]" | tr '\n' ' ') "
  work=" $(yq -r "($q // [])[]" "$root/$y" | tr '\n' ' ') "
  for t in $work; do [[ "$head" == *" $t "* ]] || spl_th_cnf_set "$wt/$y" add "$t" "$which" >/dev/null || return 1; done
  for t in $head; do [[ "$work" == *" $t "* ]] || spl_th_cnf_set "$wt/$y" del "$t" "$which" >/dev/null || return 1; done
}

# spl_th_root_sync <root> <br> <path...>: the tree that kept the edit is
# brought onto the trunk that now holds it, so it is clean again and a later
# `git merge --ff-only` is not refused over those paths. Only when it is on
# <br>, has no other change, and each path already equals origin/<br>;
# otherwise it is left as it is (logged). Content never changes.
spl_th_root_sync() {
  local root="$1" br="$2"; shift 2
  local p other
  [[ "$(git -C "$root" symbolic-ref -q --short HEAD)" == "$br" ]] || { do_log "INFO $root is not on $br: its cnf edit stays uncommitted (same content as the trunk)"; return 0; }
  for p in "$@"; do
    git -C "$root" diff --quiet "origin/$br" -- "$p" || { do_log "INFO $root $p differs from origin/$br: left uncommitted"; return 0; }
  done
  other="$(git -C "$root" status --porcelain --untracked-files=no -- . "${@/#/:!}")"
  [[ -z "$other" ]] || { do_log "INFO $root has other changes: its cnf edit stays uncommitted (same content as the trunk)"; return 0; }
  git -C "$root" checkout -q -- "$@" &&
    git -C "$root" merge -q --ff-only "origin/$br" 2>/dev/null && { do_log "INFO $root fast-forwarded onto origin/$br"; return 0; }
  git -C "$root" restore --source="origin/$br" --worktree -- "$@"
  do_log "INFO $root could not fast-forward onto origin/$br: its cnf edit stays uncommitted (same content as the trunk)"
}
