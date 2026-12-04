#!/bin/bash
#------------------------------------------------------------------------------
# @description SPL-7243: drop ONE placeholder line from the private overlay
# @description (spec 158), and only once nothing that reads the overlay every
# @description minute still needs it. The tenant-host reserve cron
# @description (do_spl_tenant_host_reserve) resolves dev.env.yaml and
# @description prd.env.yaml from the checkout its cron line cds into; a line
# @description dropped while that checkout still names the placeholder makes
# @description every pass FATAL in spl_private_resolve ("names placeholder(s)
# @description the private overlay does not map"), dev and prd, until that
# @description checkout is fast-forwarded (sat, 2026-12-03 23:27Z, n=1).
# @description   1. only on the overlay's master box (SPL_PRIVATE_MASTER_BOX)
# @description   2. the placeholder must be mapped (and to PRIVATE_DROP_SLUG
# @description      when given); trunk (origin/master) must no longer name it
# @description   3. the reserve cron's checkout (its `# <org>-<app>:tenant-
# @description      host-reserve` line) must not name it either: when it does,
# @description      it is fast-forwarded to origin/master if it is on master,
# @description      clean and behind; else refused, nothing dropped
# @description   4. the line goes under the overlay lock (mode 600 kept), the
# @description      reserve is marked unpublished (its next run sets the
# @description      secret) and the placeholder leaves <reserve>/dispatched
# @description No log line names a slug. Dry run unless DRY_RUN=0. Callers
# @description in code (an e2e teardown) call spl_private_overlay_drop.
# @param PRIVATE_DROP_TOKEN (required) - the placeholder, ws-hidden-NN
# @param PRIVATE_DROP_SLUG (optional) - the slug the placeholder must map to; refused when it maps another
# @param SPL_PRIVATE_MASTER_BOX (optional) - default sat
# @param RESERVE_STATE_DIR (optional) - default <var>/<org>/<app>/tenant-host-reserve
# @param PRIVATE_OVERLAY_CRONTAB (optional, tests) - the crontab command, default crontab
# @param DRY_RUN (optional) - 1 (default) or 0
# @example PRIVATE_DROP_TOKEN=ws-hidden-20 ./run -a do_spl_private_overlay_drop
# @example PRIVATE_DROP_TOKEN=ws-hidden-20 DRY_RUN=0 ./run -a do_spl_private_overlay_drop
#------------------------------------------------------------------------------
do_spl_private_overlay_drop() {
  do_require_bin git flock || return 1
  local master="${SPL_PRIVATE_MASTER_BOX:-sat}" here
  here="$(spl_desk_box_default)"
  [[ "$here" == "$master" ]] ||
    { do_log "FATAL this box ($here) does not hold the master private overlay (box $master): nothing dropped (a pull overwrites this copy)"; return 1; }
  spl_th_private_lib || return 1
  if spl_dry_run; then
    spl_pod_ready "${PRIVATE_DROP_TOKEN:-}" "${PRIVATE_DROP_SLUG:-}" 1 || return 1
    do_log "OK DRY_RUN nothing was dropped. Re-run with DRY_RUN=0"
    return 0
  else local drc=$?; [[ $drc -eq 1 ]] || return 1; fi
  spl_private_overlay_drop "${PRIVATE_DROP_TOKEN:-}" "${PRIVATE_DROP_SLUG:-}"
}

# spl_private_overlay_drop <placeholder> [slug]: steps 2 to 4 above, for real
spl_private_overlay_drop() {
  local tok="$1" slug="${2:-}" f rs map
  spl_pod_ready "$tok" "$slug" 0 || return 1
  f="$(spl_private_cnf_path)"
  (
    umask 077
    exec {lk}>"$f.lock" || exit 1
    flock -w "${SPL_PRIVATE_LOCK_WAIT:-30}" "$lk" ||
      { do_log "FATAL another writer holds $f.lock (waited ${SPL_PRIVATE_LOCK_WAIT:-30} s): nothing dropped"; exit 1; }
    awk -v k="$tok" '
      /^[^[:space:]#]/ { sec = $0; sub(/:.*/, "", sec) }
      sec == "workspaces" && index($0, "  " k ":") == 1 { next }
      { print }
    ' "$f" >"$f.tmp.$$" && chmod 600 "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f" || { rm -f "$f.tmp.$$"; exit 1; }
  ) || return 1
  map="$(spl_private_map)" || return 1
  ! awk -F'\t' -v k="$tok" '$1 == k { f = 1 } END { exit !f }' <<<"$map" || { do_log "FATAL the overlay still maps $tok"; return 1; }
  rs="${RESERVE_STATE_DIR:-}"
  [[ -n "$rs" ]] || spl_var_app_subdir rs tenant-host-reserve || { do_log "FATAL no reserve state dir (set RESERVE_STATE_DIR)"; return 1; }
  mkdir -p "$rs" && touch "$rs/unpublished" || return 1
  if [[ -f "$rs/dispatched" ]]; then
    awk -v k="$tok" '$2 != k' "$rs/dispatched" >"$rs/dispatched.tmp.$$" && mv -f "$rs/dispatched.tmp.$$" "$rs/dispatched" || return 1
  fi
  do_log "OK $tok dropped from the private overlay; the reserve cron publishes the secret on its next run"
}

# spl_pod_ready <placeholder> <slug|""> <dry>: 0 when the line may go now
# (steps 2 and 3); a dry run only says the checkout's fast-forward
spl_pod_ready() {
  local tok="$1" slug="$2" dry="$3" oa map cur root
  [[ "$tok" =~ ^ws-hidden-[0-9][0-9]+$ ]] || { do_log "FATAL PRIVATE_DROP_TOKEN must be a placeholder ws-hidden-NN, got '$tok'"; return 1; }
  map="$(spl_private_map)" || return 1
  cur="$(awk -F'\t' -v k="$tok" '$1 == k { print $2 }' <<<"$map")"
  [[ -n "$cur" ]] || { do_log "FATAL the private overlay does not map $tok: nothing to drop"; return 1; }
  [[ -z "$slug" || "$cur" == "$slug" ]] || { do_log "FATAL $tok maps another slug than the one given: nothing dropped"; return 1; }
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  git -C "$APP_PATH" fetch -q origin master 2>/dev/null || { do_log "FATAL git fetch origin master failed: trunk's cnf unread, nothing dropped"; return 1; }
  ! spl_pod_names "$APP_PATH" origin/master "$oa" "$tok" ||
    { do_log "FATAL trunk's $oa-cnf still names $tok: land its drop first, nothing dropped"; return 1; }
  root="$(spl_pod_cron_root "$oa")" || return 1
  [[ -n "$root" ]] || { do_log "INFO no tenant-host-reserve cron line here: no reader checkout to wait for"; return 0; }
  spl_pod_names "$root" "" "$oa" "$tok" || { do_log "OK the reserve cron's checkout no longer names $tok"; return 0; }
  spl_pod_ff "$root" "$dry" || return 1
  (( dry )) && return 0
  ! spl_pod_names "$root" "" "$oa" "$tok" ||
    { do_log "FATAL the reserve cron's checkout still names $tok after its fast-forward: nothing dropped"; return 1; }
  do_log "OK the reserve cron's checkout no longer names $tok (fast-forwarded)"
}

# spl_pod_names <repo> <ref|""> <org-app> <placeholder>: 0 when an
# <org-app>-cnf/<org-app>/*.env.yaml of the ref (with "": of the working
# tree) names the placeholder as a word
spl_pod_names() {
  local repo="$1" ref="$2" oa="$3" re="(^|[^a-z0-9-])$4([^a-z0-9-]|\$)"
  if [[ -n "$ref" ]]; then
    git -C "$repo" grep -qE "$re" "$ref" -- "$oa-cnf/$oa/*.env.yaml" 2>/dev/null
  else
    grep -qsE "$re" "$repo/$oa-cnf/$oa/"*.env.yaml
  fi
}

# spl_pod_cron_root <org-app> -> the top of the git tree the reserve cron line
# cds into; empty when this crontab has no such line
spl_pod_cron_root() {
  local line dir
  line="$(${PRIVATE_OVERLAY_CRONTAB:-crontab} -l 2>/dev/null | box_update_cron_tagged "$1:tenant-host-reserve" | sed -n 1p)"
  [[ -n "$line" ]] || return 0
  dir="$(sed -nE 's/^.* cd ([^ ]+) && .*$/\1/p' <<<"$line")"
  [[ -n "$dir" ]] && git -C "$dir" rev-parse --show-toplevel 2>/dev/null ||
    { do_log "FATAL the tenant-host-reserve cron line cds into no git tree ('$dir'): nothing dropped"; return 1; }
}

# spl_pod_ff <root> <dry>: fast-forward the checkout to origin/master when it
# is on master and clean (the fleet's rule for the main checkout); else refuse
spl_pod_ff() {
  local root="$1" dry="$2" br
  br="$(git -C "$root" symbolic-ref -q --short HEAD)"
  [[ "$br" == master ]] || { do_log "FATAL the reserve cron's checkout $root is on '${br:-a detached HEAD}', not master: fast-forward it by hand, nothing dropped"; return 1; }
  [[ -z "$(git -C "$root" status --porcelain --untracked-files=no)" ]] ||
    { do_log "FATAL the reserve cron's checkout $root has local changes: nothing dropped. When it is clean: git -C $root merge --ff-only origin/master"; return 1; }
  git -C "$root" fetch -q origin master 2>/dev/null || { do_log "FATAL git fetch in $root failed: nothing dropped"; return 1; }
  if (( dry )); then do_log "INFO DRY_RUN would fast-forward $root to origin/master, then drop the line"; return 0; fi
  git -C "$root" merge -q --ff-only origin/master >/dev/null 2>&1 ||
    { do_log "FATAL $root does not fast-forward to origin/master: nothing dropped"; return 1; }
}
