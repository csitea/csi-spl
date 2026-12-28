#!/bin/bash
#------------------------------------------------------------------------------
# spec 203 row B7: what is there of ONE workspace, counted. A library for
# do_spl_workspace_delete: phase 1 (inventory) and phase 8 (re-count) read the
# same stores with the same code. Counts only, never a name of customer content
# (spec 203 3.5). Nothing here changes a store.
#   SPL_WDX[<store>]=<n>   the counts
#   SPL_WDX_UNREAD         the stores that could not be read: never taken as 0
# It reads what spl-workspace-delete-facts.func.sh set.
#------------------------------------------------------------------------------

# _spl_wdx_put <store> <cmd...>: the number cmd prints, or the store is unread.
_spl_wdx_put() {
  local s="$1" n; shift
  if n="$("$@")" && [[ "$n" =~ ^[0-9]+$ ]]; then SPL_WDX[$s]="$n"
  else SPL_WDX_UNREAD+=" $s"; [[ -z "$n" ]] || tail -2 <<<"$n"; fi
}

# spl_wdx_count <inventory|recount> <tenant>: every store but the hub's own
# tables. All are tried, so one run names every unread one. rc 1 = some unread.
spl_wdx_count() {
  local s rc=0
  declare -gA SPL_WDX=(); SPL_WDX_UNREAD=""
  "spl_workspace_gcs_$1" "$2" "$SPL_WDX_KEYS" || rc=$?
  if ((rc == 0 || rc == 3)); then for s in "${!SPL_WSGCS_COUNT[@]}"; do SPL_WDX[$s]="${SPL_WSGCS_COUNT[$s]}"; done
  else SPL_WDX_UNREAD+=" gcs"; fi
  _spl_wdx_put 052_bucket _spl_wdx_bucket "$2"
  _spl_wdx_put 062_vm _spl_wdx_vm "$2"
  _spl_wdx_put 025_dns _spl_wdx_dns "$2"
  _spl_wdx_put cnf_host _spl_wdx_cnf_host "$2"
  _spl_wdx_put 021_sites _spl_wdx_sites "$2"
  _spl_wdx_put repo _spl_wdx_repo_left
  if [[ "${BOX_CLEANUP:-1}" == 1 ]]; then
    for s in $SPL_WDX_BOXES; do _spl_wdx_put "box_$s" _spl_wdx_box "$2" "$s"; done
    [[ -n "$SPL_WDX_BOXES" ]] || SPL_WDX_UNREAD+=" boxes"
  fi
  for s in $(printf '%s\n' "${!SPL_WDX[@]}" | sort); do do_log "INFO $1 $s=${SPL_WDX[$s]}"; done
  [[ -z "$SPL_WDX_UNREAD" ]] || { do_log "FATAL not read, so not counted as 0:$SPL_WDX_UNREAD"; return 1; }
}

_spl_wdx_bucket() {
  local b out
  b="gs://$(yq -r '.env.steps."052-gcs-workspace-docs".bucket_prefix' "$SPL_CNF")$1"
  if out="$(gcloud storage buckets describe "$b" --account="$GCP_ACCOUNT" --format='value(name)' 2>&1)"; then echo 1; return; fi
  grep -F "$b not found: 404" <<<"$out" >/dev/null && echo 0
}

# the VM by its label, not by this box's runtime map: another box may hold the
# map. A project with the Compute API off holds no VM.
_spl_wdx_vm() {
  local out
  if out="$(gcloud compute instances list --filter="labels.workspace=$1" --format='value(name)' --project="$SPL_PROJECT" --account="$GCP_ACCOUNT" --quiet 2>/dev/null)"; then grep -c . <<<"$out" || true; return 0; fi
  out="$(gcloud services list --enabled --filter=config.name=compute.googleapis.com --format='value(config.name)' --project="$SPL_PROJECT" --account="$GCP_ACCOUNT" 2>/dev/null)" &&
    [[ -z "$out" ]] && echo 0
}

_spl_wdx_dns() {
  local z out
  z="$(yq -r '.env.steps."025-gcp-dns-zone".zone_name // ""' "$SPL_CNF")" && [[ -n "$z" ]] || return 1
  out="$(gcloud dns record-sets list --zone="$z" --name="$1.$SPL_FQDN." --format='value(type)' --project="$SPL_PROJECT" --account="$GCP_ACCOUNT" 2>/dev/null)" || return 1
  grep -c . <<<"$out" || true
}

_spl_wdx_cnf_host() {
  T="$1" yq -r '[(.env.dns.mapped_tenants // [])[], (.env.steps."052-gcs-workspace-docs".workspaces // [])[]] | map(select(. == strenv(T))) | length' "$SPL_CNF"
}

_spl_wdx_sites() {
  local out
  out="$(spl_wdx_state spl_wdel_sites "$1")" || return 1
  grep -c . <<<"$out" || true
}

# what a dry run of the box teardown says it would still do, as a count
_spl_wdx_box() {
  local out
  out="$(DRY_RUN=1 REPO_SLUG="$SPL_WDX_REPO" spl_wdel_boxes_down "$1" "$2" 2>&1)" || { tail -3 <<<"$out" >&2; return 1; }
  grep -c 'DRY_RUN would' <<<"$out" || true
}

_spl_wdx_repo_left() {
  local rc=0
  [[ -n "$SPL_WDX_REPO" ]] || { echo 0; return 0; }
  spl_wdel_gh_name "$SPL_WDX_REPO" >/dev/null || rc=$?
  case "$rc" in 0) echo 1 ;; 4) echo 0 ;; *) return 1 ;; esac
}
