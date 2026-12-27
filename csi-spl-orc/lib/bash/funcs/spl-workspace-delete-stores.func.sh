#!/bin/bash
#------------------------------------------------------------------------------
# spec 203 row B6: the stores of ONE workspace that live outside Postgres and
# GCS, each as a check or erase step the full deletion (do_spl_workspace_delete,
# row B7) and do_spl_box_workspace_teardown call:
#   desks   <state root>/desk/<WS> on this box, its sidecars stopped first
#   boxes   do_spl_box_workspace_teardown on every named box, over ssh
#   vm      the 062 private VM (Phase 3)
#   host    052 bucket, 019 domain, 025 records, the trunk's cnf, a matching
#           021 site, the tenant_hosts row (Phase 6)
#   repo    the workspace's own GitHub repository (Phase 7) and its clones on a
#           box; the workspace_repos rows are recorded before Phase 5
# Every step refuses a protected workspace, plans only with DRY_RUN=1 (the
# default) and is safe to run again. A thing that cannot be read is refused,
# never taken as absent.
#------------------------------------------------------------------------------

# spl_wdel_refuse_protected <tenant>: rc 0 when the workspace may be deleted.
# The static list has no override (spec 203 3.3); the apex tenant is read from
# the resolved cnf when one is loaded.
spl_wdel_refuse_protected() {
  local apex=""
  spl_require_tenant_slug "${1:-}" || return 1
  [[ -z "${SPL_CNF:-}" || ! -r "${SPL_CNF:-}" ]] ||
    apex="$(yq -r '.env.steps."019-firebase-static-site".wui_default_tenant // ""' "$SPL_CNF")" ||
    { do_log "FATAL cannot read the apex workspace from $SPL_CNF"; return 1; }
  case "$1" in
    t1|csitea|system|"$apex") do_log "FATAL workspace '$1' is protected: it is never deleted"; return 2 ;;
  esac
}

# spl_wdel_as <user> <cmd...>: runs cmd as that user, directly when it is us.
spl_wdel_as() {
  local u="$1"; shift
  if [[ "$u" == "$(id -un)" ]]; then "$@"; else sudo -n -u "$u" -- "$@"; fi
}

# spl_wdel_desk_dirs <tenant> -> "<user>\t<state root>\t<dir>" per desk dir of
# the workspace on this box, over every root of spl_desk_roots; .wdel-<WS> is
# one an earlier run had set aside. rc 1 when a root cannot be read.
spl_wdel_desk_dirs() {
  local t="$1" u r d roots
  roots="$(spl_desk_roots)" || return 1
  while IFS=$'\t' read -r u r; do
    [[ -n "$r" ]] || continue
    spl_wdel_as "$u" true 2>/dev/null </dev/null ||
      { do_log "FATAL cannot read $u's desk root $r (no sudo -n -u $u): its desks of '$t' are unknown" >&2; return 1; }
    for d in "$r/desk/.wdel-$t" "$r/desk/$t"; do
      # shellcheck disable=SC2016 # $1 is the inner shell's
      spl_wdel_as "$u" sh -c '[ -e "$1" ] || [ -L "$1" ]' _ "$d" </dev/null && printf '%s\t%s\t%s\n' "$u" "$r" "$d"
    done
  done <<<"$roots"
  return 0
}

# spl_wdel_desk_left <tenant>: the verify step. rc 0 when no desk dir of the
# workspace is left on this box, else 3 with one line per leftover.
spl_wdel_desk_left() {
  local rows u r d
  rows="$(spl_wdel_desk_dirs "$1")" || return 1
  [[ -n "$rows" ]] || { do_log "OK no desk dir of '$1' on this box (${ENV:-})"; return 0; }
  while IFS=$'\t' read -r u r d; do do_log "FATAL leftover desk dir of '$1': $d (owner $u)"; done <<<"$rows"
  return 3
}

# spl_wdel_desk_boxes <user> <dir> -> the desk box ids under a desk dir.
spl_wdel_desk_boxes() {
  spl_wdel_as "$1" find "$2" -mindepth 2 -maxdepth 2 -type d -name spool </dev/null |
    awk -F/ '{ print $(NF - 1) }' | sort
}

# spl_wdel_desk_live <user> <dir>: rc 0 when a hub-run sidecar whose pid file
# is under the dir still runs.
spl_wdel_desk_live() {
  local p
  # shellcheck disable=SC2016 # expanded by the inner shell
  while read -r p; do
    [[ "$p" =~ ^[0-9]+$ ]] && tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null | grep ' hub-run' >/dev/null && return 0
  done < <(spl_wdel_as "$1" sh -c 'cat "$1"/*/spool/.hub/hub-run.pid 2>/dev/null' _ "$2" </dev/null)
  return 1
}

# spl_wdel_desk_stop <tenant> <user> <root> <dir>: do_spl_desk_down DESK_ALL=1
# for every desk box under the dir, as the user the root belongs to.
spl_wdel_desk_stop() {
  local t="$1" u="$2" r="$3" d="$4" b h rc=0
  h="$(getent passwd "$u" | cut -d: -f6)"
  while read -r b; do
    [[ -n "$b" ]] || continue
    if [[ "$u" == "$(id -un)" ]]; then
      ( SPL_STATE_DIR="$r" TENANT_ID="$t" DESK_BOX="$b" DESK_AGENT="" DESK_ALL=1 DRY_RUN=0 do_spl_desk_down ) </dev/null || rc=1
    else
      ( cd "$PROJ_PATH" && sudo -n -u "$u" env HOME="$h" ENV="$ENV" SPL_STATE_DIR="$r" TENANT_ID="$t" DESK_BOX="$b" \
          DESK_ALL=1 DRY_RUN=0 ./run -a do_spl_desk_down ) </dev/null || rc=1
    fi
  done < <(spl_wdel_desk_boxes "$u" "$d")
  return "$rc"
}

# spl_wdel_desk_down <tenant>: stops the workspace's sidecars on this box and
# removes its desk dirs. The dir is renamed to .wdel-<WS> first, which hides it
# from the reconcile cron's glob; a sidecar the cron restarted in between is
# stopped by a second round.
spl_wdel_desk_down() {
  local t="$1" rows u r d hid i dry=1
  spl_wdel_refuse_protected "$t" || return 1
  if spl_dry_run; then :; else i=$?; [[ $i -eq 1 ]] || return 1; dry=0; fi
  rows="$(spl_wdel_desk_dirs "$t")" || return 1
  [[ -n "$rows" ]] || { do_log "OK no desk dir of '$t' on this box ($ENV)"; return 0; }
  while IFS=$'\t' read -r u r d <&8; do
    spl_wdel_as "$u" test ! -L "$d" </dev/null || { do_log "FATAL $d is a symlink: refusing to follow it"; return 1; }
    if (( dry )); then
      do_log "INFO DRY_RUN would stop the sidecar(s) of $(spl_wdel_desk_boxes "$u" "$d" | paste -sd' ') and remove $d (owner $u)"; continue
    fi
    hid="$r/desk/.wdel-$t"
    for i in 1 2 3; do
      if [[ "$d" != "$hid" ]]; then
        spl_wdel_desk_stop "$t" "$u" "$r" "$d" || { do_log "FATAL a sidecar of '$t' under $d did not stop; nothing removed"; return 1; }
        spl_wdel_as "$u" mv -T -- "$d" "$hid" </dev/null || { do_log "FATAL cannot rename $d"; return 1; }
      fi
      spl_wdel_desk_live "$u" "$hid" || break
      (( i < 3 )) || { do_log "FATAL a sidecar of '$t' keeps running from $hid; not removed"; return 1; }
      d="$r/desk/$t"
      spl_wdel_as "$u" mv -T -- "$hid" "$d" </dev/null || { do_log "FATAL a sidecar of '$t' runs from $hid and $d is taken"; return 1; }
    done
    spl_wdel_as "$u" rm -rf --one-file-system -- "$hid" </dev/null
    do_log "OK removed the desk dir $r/desk/$t (owner $u)"
  done 8<<<"$rows"
  (( dry )) || spl_wdel_desk_left "$t"
}

# spl_wdel_boxes_down <tenant> <box>...: do_spl_box_workspace_teardown on each
# box: "local" here, any other over ssh. BOX_SSH_<BOX> is its ssh destination
# (default the box id), WDEL_DIR_<BOX> its checkout (default this box's
# SPL_DESK_DIR), WDEL_SSH the ssh command. Every box is tried; rc 1 names the
# ones that failed. DRY_RUN passes through, and REPO_SLUG, the slug
# spl_wdel_repo_slug printed.
spl_wdel_boxes_down() {
  local t="$1" b bad=""; shift
  spl_wdel_refuse_protected "$t" || return 1
  (( $# )) || { do_log "FATAL no box named for the teardown of '$t'"; return 1; }
  for b in "$@"; do
    if spl_wdel_on_box "$b" ENV="$ENV" TENANT_ID="$t" REPO_SLUG="${REPO_SLUG:-}" CONFIRM_TENANT_ID="${CONFIRM_TENANT_ID:-}" DRY_RUN="${DRY_RUN:-1}"; then
      do_log "OK box $b: teardown of '$t' passed (DRY_RUN=${DRY_RUN:-1})"
    else bad+=" $b"; do_log "FAIL box $b: teardown of '$t' failed"; fi
  done
  [[ -z "$bad" ]] || { do_log "FATAL '$t' is not off these boxes:$bad"; return 1; }
}

# spl_wdel_on_box <box> <VAR=value>...: that action with those vars on one
# box. The values reach a remote shell, so only plain ones pass.
spl_wdel_on_box() {
  local b="$1" k v dest dir a; shift
  [[ "$b" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL not a box id: '$b'"; return 1; }
  for a in "$@"; do
    [[ "$a" =~ ^[A-Z_]+=[A-Za-z0-9._/-]*$ ]] || { do_log "FATAL refused, not a plain value: ${a%%=*}"; return 1; }
  done
  if [[ "$b" == local ]]; then
    ( for a in "$@"; do export "${a?}"; done; do_spl_box_workspace_teardown ) </dev/null; return
  fi
  k="$(tr 'a-z-' 'A-Z_' <<<"$b")"; v="BOX_SSH_$k"; dest="${!v:-$b}"; v="WDEL_DIR_$k"
  spl_run_paths || return 1
  dir="${!v:-$SPL_DESK_DIR}"
  [[ "$dir" =~ ^/[A-Za-z0-9._/-]+$ && "$dest" =~ ^[A-Za-z0-9_][A-Za-z0-9._@-]*$ ]] ||
    { do_log "FATAL box $b: bad ssh destination or checkout dir"; return 1; }
  local -a sshc
  read -ra sshc <<<"${WDEL_SSH:-ssh}"
  "${sshc[@]}" -o BatchMode=yes -o ConnectTimeout=10 "$dest" bash -s <<<"cd $dir/${PROJ_PATH##*/} && env $* ./run -a do_spl_box_workspace_teardown </dev/null"
}

# spl_wdel_owner_go: on prd a live erase needs the owner's go message id.
spl_wdel_owner_go() {
  [[ "$ENV" != prd || "${OWNER_GO:-}" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})?$ ]] && return 0
  do_log "FATAL ENV=prd DRY_RUN=0 needs OWNER_GO, the owner's go message id; nothing ran"; return 1
}

# spl_wdel_state_file <tenant> <name> -> the box's state file of this deletion,
# $SPL_VAR_APP_DIR/workspace-delete/<env>-<WS>.<name> (never git).
spl_wdel_state_file() {
  local d
  spl_var_app_subdir d workspace-delete || { do_log "FATAL no state dir (SPL_VAR_APP_DIR)" >&2; return 1; }
  (umask 077; mkdir -p "$d") || { do_log "FATAL cannot make $d" >&2; return 1; }
  printf '%s/%s-%s.%s\n' "$d" "$ENV" "$1" "$2"
}

# spl_wdel_vm_down <tenant>: Phase 3. The workspace's 062 VM, its SA and role
# bindings, through the destroy-only gate of do_spl_private_ws_cancel; the map
# entry leaves last, so a failed apply is planned again by the next run.
spl_wdel_vm_down() {
  # shellcheck disable=SC2034 # the _spl_pwv_* / _spl_pwc_* helpers read it
  local SPL_PWV_STEP=062-gcp-workspace-vms t="$1" dry=1 map cur new out rc lk
  spl_wdel_refuse_protected "$t" || return 1
  if spl_dry_run; then :; else rc=$?; [[ $rc -eq 1 ]] || return 1; dry=0; spl_wdel_owner_go || return 1; fi
  map="$(_spl_pwv_map_file "$ENV")" || { printf '%s\n' "$map"; return 1; }
  [[ -e "$map" ]] || { do_log "INFO no VM map $map on this box: no 062 VM known for '$t'"; return 0; }
  exec {lk}>"$map.lock" && flock -n "$lk" || { do_log "FATAL another run holds $map.lock"; return 1; }
  cur="$(_spl_pwv_map_read "$map")" || { exec {lk}>&-; return 1; }
  if [[ "$(jq -r --arg t "$t" 'has($t)' <<<"$cur")" != true ]]; then
    exec {lk}>&-; do_log "OK '$t' has no 062 VM in the map $map"; return 0
  fi
  new="$(jq -cS --arg t "$t" 'del(.[$t])' <<<"$cur")" && _spl_wdel_vm_run "$t" "$map" "$new" "$dry"; rc=$?
  exec {lk}>&-
  return "$rc"
}

# _spl_wdel_vm_run <tenant> <map file> <new map> <dry>: plan, gate, apply, map.
_spl_wdel_vm_run() {
  local t="$1" map="$2" new="$3" out rc OWNER_GO="${OWNER_GO:-none ($ENV)}"
  _spl_pwv_tfvars_ok "$ENV" || return 1
  out="$(TF_VAR_workspace_vms="$new" make --no-print-directory -C "$PROJ_PATH" do-tf-plan ENV="$ENV" STEP="$SPL_PWV_STEP" 2>&1)" ||
    { printf '%s\n' "$out" | tail -20; do_log "FATAL make do-tf-plan $SPL_PWV_STEP $ENV failed; nothing deleted"; return 1; }
  _spl_pwc_plan_gate "$out" "$t"; rc=$?
  (( rc == 0 || rc == 3 )) || return 1
  if (( $4 )); then do_log "OK DRY_RUN would destroy the 062 VM of '$t' ($ENV); nothing deleted, the map unchanged"; return 0; fi
  _spl_pwc_apply "$ENV" "$t" "$new" "$rc" "$map" && _spl_pwv_map_write "$map" "$new" || return 1
  do_log "OK the 062 VM of '$t' ($ENV) is destroyed and out of the map $map"
}

# spl_wdel_host_down <tenant>: Phase 6, after the tenants row is gone
# (do_spl_tenant_host_deprovision refuses before that, and no FORCE is passed).
spl_wdel_host_down() {
  local t="$1" rc sites
  spl_wdel_refuse_protected "$t" || return 1
  do_spl_cloud_cnf || return 1
  spl_wdel_refuse_protected "$t" || return 1 # again: the apex is known now
  sites="$(spl_wdel_sites "$t")" || { printf '%s\n' "$sites"; return 1; }
  if spl_dry_run; then
    TENANT_ID="$t" do_spl_tenant_host_deprovision || return 1
    do_log "INFO DRY_RUN 021 sites of '$t' to disable and take down: $(paste -sd' ' <<<"$sites")"
    do_log "INFO DRY_RUN would then push the cnf removal and delete the tenant_hosts row"; return 0
  else rc=$?; [[ $rc -eq 1 ]] || return 1; fi
  spl_wdel_owner_go && spl_th_issue_ok || return 1
  FORCE=0 MARK_DB=1 TENANT_ID="$t" do_spl_tenant_host_deprovision || return 1
  spl_wdel_host_publish "$t" || return 1
  spl_wdel_sites_down "$t" "$sites" || return 1
  spl_wdel_host_row "$t"
}

# spl_wdel_host_publish <tenant>: lands the cnf removal, when the trunk still
# lists the workspace (a second run finds it gone and pushes nothing).
spl_wdel_host_publish() {
  local t="$1" br="${CNF_GIT_BRANCH:-master}" f listed=0
  if [[ "${CNF_PUSH:-1}" == 1 ]]; then
    f="$(mktemp)" || return 1
    git -C "$APP_PATH" fetch -q origin "$br" &&
      git -C "$APP_PATH" show "origin/$br:$SPL_ORG_APP-cnf/$SPL_ORG_APP/$ENV.env.yaml" >"$f" && [[ -s "$f" ]] ||
      { rm -f "$f"; do_log "FATAL cannot read the $ENV cnf of origin/$br"; return 1; }
    if spl_th_cnf_has "$f" "$t" || spl_th_docs_has "$f" "$t"; then listed=1; fi
    rm -f "$f"
    (( listed )) || { do_log "OK origin/$br lists no host of the workspace: nothing to push"; return 0; }
  fi
  spl_th_cnf_publish orc "$ENV tenant host -$t (workspace deletion)"
}

# spl_wdel_host_row <tenant>: the final tenant_hosts row, only once it reads
# removed; rc 1 when a row is left.
spl_wdel_host_row() {
  local out left
  do_gcp_pin_account "$SPL_CNF" || return 1
  out="$(spl_via_proxy _spl_wdel_host_row_sql "$1")" || { do_log "FATAL the tenant_hosts row of '$1' was not deleted"; return 1; }
  left="$(awk '$1 == "left" { print $2 }' <<<"$out" | tail -1)"
  [[ "$left" == 0 ]] || { do_log "FATAL tenant_hosts still holds '$1' (rows not in status removed: ${left:-unread})"; return 1; }
  do_log "OK no tenant_hosts row of '$1'"
}

_spl_wdel_host_row_sql() {
  spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -F ' ' -v ON_ERROR_STOP=1 -v t="$1" <<'SQL'
BEGIN;
SET LOCAL app.rls_scope = 'operator';
DELETE FROM tenant_hosts WHERE tenant_id = :'t' AND status = 'removed';
SELECT 'left', count(*) FROM tenant_hosts WHERE tenant_id = :'t';
COMMIT;
SQL
}

# spl_wdel_sites <tenant> -> "<name>|<site_id>" per 021 site of the workspace:
# its name is the slug or ends in .<slug> (the host is <name>.<fqdn>), read from
# the resolved cnf and from the record of a run that died half way.
spl_wdel_sites() {
  local rows rec
  rec="$(spl_wdel_state_file "$1" sites)" || return 1
  rows="$(yq -r '(.env.steps."021-firebase-hosted-sites".sites // {}) | to_entries[] | .key + "|" + (.value.site_id // "")' "$SPL_CNF")" ||
    { do_log "FATAL cannot read steps.021-firebase-hosted-sites from the cnf"; return 1; }
  { awk -F'|' -v t="$1" '$1 == t || (length($1) > length(t) && substr($1, length($1) - length(t)) == "." t)' <<<"$rows"
    if [[ -r "$rec" ]]; then cat "$rec"; fi; } | sort -u
}

# spl_wdel_sites_down <tenant> <sites>: per 021 site: the release disabled, the
# cnf entry removed (left in the tree to commit, as spl_th_cnf_push carries the
# host lists only), the site id taken out of the state (never destroyed:
# Firebase burns a deleted id), then domain + records destroyed.
spl_wdel_sites_down() {
  local t="$1" sites="$2" rec n id
  [[ -n "$sites" ]] || { do_log "OK no 021 hosted site of '$t'"; return 0; }
  rec="$(spl_wdel_state_file "$t" sites)" || return 1
  (umask 077; printf '%s\n' "$sites" >"$rec") || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  while IFS='|' read -r n id <&7; do
    [[ "$id" =~ ^[a-z0-9][a-z0-9-]{4,28}[a-z0-9]$ ]] || { do_log "FATAL 021 site '$n' has no usable site_id: '$id'"; return 1; }
    spl_wdel_site_disable "$id" && spl_wdel_site_cnf_del "$t" "$n" && spl_wdel_site_destroy "$n" || return 1
  done 7<<<"$sites"
  rm -f "$rec"
  do_log "WARN the 021 removal is UNCOMMITTED in $APP_PATH ($SPL_ORG_APP-cnf): commit and push it, or the next render from trunk brings the site back"
}

# spl_wdel_site_disable <site_id>: a SITE_DISABLE release on the live channel
# (what `firebase hosting:disable` posts), then https://<site_id>.web.app must
# answer 404.
spl_wdel_site_disable() {
  local out code="" i
  out="$(_wui_rb_api POST "sites/$1/channels/live/releases" '{"type":"SITE_DISABLE","message":"workspace deletion"}')"
  [[ "$(jq -r '.type // ""' <<<"$out" 2>/dev/null)" == SITE_DISABLE ]] ||
    { do_log "FATAL site $1 was not disabled: $(jq -c '.error? // .' <<<"$out" 2>/dev/null | cut -c1-300)"; return 1; }
  for i in 1 2 3 4 5 6; do
    code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "https://$1.web.app/?ts=$i" 2>/dev/null)"
    [[ "$code" == 404 ]] && { do_log "OK site $1 is disabled: https://$1.web.app -> 404"; return 0; }
    sleep "${WDEL_SITE_WAIT_S:-10}"
  done
  do_log "FATAL https://$1.web.app still answers ${code:-nothing} after the disable"; return 1
}

# spl_wdel_site_cnf_del <tenant> <site name>: the entry out of
# steps.021-firebase-hosted-sites.sites of <env>.env.yaml and all.env.yaml, and
# 021 rendered. Keys only all.env.yaml held move to the other env's entry when
# it still lists the site, which is then rendered too.
spl_wdel_site_cnf_del() {
  local tok cnf out e f
  cnf="$(spl_th_cnf_file)" && tok="$(spl_th_token "$1")" || return 1
  tok="${2%"$1"}$tok"
  out="$(python3 "$PROJ_PATH/src/bash/scripts/wdel-site-cnf-del.py" "$cnf" "$tok")" || { do_log "FATAL cannot edit the 021 sites: $out"; return 1; }
  for e in "$ENV" $out; do
    ( ENV="$e"; spl_th_make do-generate-config-for-step STEP=021-firebase-hosted-sites ) >/dev/null ||
      { do_log "FATAL render of 021-firebase-hosted-sites for $e failed"; return 1; }
  done
  f="${cnf%/*}/$ENV/tf/021-firebase-hosted-sites.vars.tfvars"
  [[ -s "$f" ]] && ! grep -qF "\"name\": \"$tok\"" "$f" || { do_log "FATAL $f still lists the site after the render"; return 1; }
}

# spl_wdel_site_allow <site name> -> the addresses its 021 plan may destroy.
spl_wdel_site_allow() {
  printf '%s["'"$1"'"]\n' google_firebase_hosting_custom_domain.site google_dns_record_set.site_a google_dns_record_set.site_txt
}

# spl_wdel_site_destroy <site name>: state rm of the site id, plan, gate, apply.
spl_wdel_site_destroy() {
  local n="$1" s=021-firebase-hosted-sites o rc
  o="$(spl_th_make do-tf-state-remove STEP="$s" TARGET="google_firebase_hosting_site.site[\\\"$n\\\"]" DRY_RUN=0)" ||
    grep -q 'No matching objects found' <<<"$o" || { tail -15 <<<"$o"; do_log "FATAL $s $ENV: the site id was not taken out of the state"; return 1; }
  o="$(spl_th_make do-tf-plan STEP="$s")"
  grep -q 'will be created' <<<"$o" && { do_log "FATAL $s $ENV: the plan creates a resource; a deletion only destroys"; return 1; }
  spl_th_plan_gate "$o" "$(spl_wdel_site_allow "$n")"; rc=$?
  [[ $rc == 3 ]] && { do_log "OK $s $ENV: nothing left to destroy"; return 0; }
  [[ $rc == 0 ]] || { do_log "FATAL STOP $s $ENV: plan refused"; return 1; }
  o="$(spl_th_make do-provision STEP="$s")"
  grep -qE 'Apply complete! Resources: 0 added, 0 changed, [1-9][0-9]* destroyed' <<<"$o" ||
    { tail -20 <<<"$o"; do_log "FATAL STOP $s $ENV: apply failed"; return 1; }
  do_log "OK $s $ENV: the custom domain and records of the site are destroyed"
}

# spl_wdel_repos_record <tenant>: the workspace_repos rows, kept in a 0600 state
# file: the hub rows are gone when Phase 7 needs them. Call it before Phase 5,
# again on every run: live rows win while the tenants row exists; once it is
# gone the record of the earlier run stays, and with none this fails.
spl_wdel_repos_record() {
  local t="$1" out f rows
  spl_wdel_refuse_protected "$t" || return 1
  f="$(spl_wdel_state_file "$t" repos.json)" || return 1
  out="$(spl_via_proxy _spl_wdel_repos_sql "$t")" && [[ "$(grep -c '^wdel-end$' <<<"$out")" == 1 ]] ||
    { do_log "FATAL cannot read the repositories of '$t' ($ENV)"; return 1; }
  if ! grep -qx 'wdel-tenant 1' <<<"$out"; then
    [[ -s "$f" ]] || { do_log "FATAL '$t' is gone from the $ENV hub and $f was never written: its repository is unknown"; return 1; }
    do_log "OK '$t' is gone from the hub: the record of an earlier run stands ($f)"; return 0
  fi
  rows="$(sed -n 's/^wdel-repo //p' <<<"$out" | jq -cs .)" && (umask 077; printf '%s\n' "$rows" >"$f.new") && mv -f -- "$f.new" "$f" ||
    { do_log "FATAL cannot write $f"; return 1; }
  do_log "OK recorded $(jq length <<<"$rows") repositories of '$t' in $f"
}

_spl_wdel_repos_sql() {
  spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v t="$1" <<'SQL'
BEGIN READ ONLY;
SET LOCAL app.rls_scope = 'operator';
SELECT 'wdel-tenant ' || count(*) FROM tenants WHERE tenant_id = :'t';
SELECT 'wdel-repo ' || json_build_object('slug', repo_slug, 'primary', is_primary, 'provider', provider, 'url', repo_web_url)
  FROM workspace_repos WHERE tenant_id = :'t' ORDER BY repo_slug;
SELECT 'wdel-end';
COMMIT;
SQL
}

# spl_wdel_repo_protected <slug>: check 1 of spec 2.9. Refuses this checkout's
# own repository and any one its tracked files name outside docs and tests (the
# hub's, the infra ones, a docs mirror): rc 0 only when git says "no match".
spl_wdel_repo_protected() {
  local s="$1" own rc
  [[ "$s" =~ ^[a-z0-9._-]+/[a-z0-9._-]+$ && ! "$s" =~ (^|/)\.\.?(/|$) ]] || { do_log "FATAL not an <owner>/<repo> slug: '$s'"; return 1; }
  own="$(git -C "$APP_PATH" remote get-url origin 2>/dev/null)" && own="$(spl_wdel_url_slug "$own")" ||
    { do_log "FATAL cannot read this checkout's own repository: nothing is erased"; return 1; }
  [[ "$s" != csitea/csi-spl && "$s" != "$own" ]] || { do_log "FATAL $s is protected: it is never erased"; return 1; }
  git -C "$APP_PATH" grep -qiIE "(^|[^A-Za-z0-9._-])${s//./\\.}([^A-Za-z0-9_-]|\$)" -- . ':!csi-spl-doc' ':!*/tests/*'; rc=$?
  (( rc == 1 )) && return 0
  do_log "FATAL $s is protected: the tracked files of $APP_PATH name it (or could not be searched, rc $rc)"; return 1
}

# spl_wdel_url_slug <git url> -> <owner>/<repo> in lower case; rc 1 when it is
# no GitHub url (an ssh host alias counts when its name holds "github").
spl_wdel_url_slug() {
  local u
  u="$(tr 'A-Z' 'a-z' <<<"$1")"
  [[ "$u" =~ ^([a-z+]+://)?([^/@]+@)?([a-z0-9.-]*github[a-z0-9.-]*)(:[0-9]+/|[:/])/?([a-z0-9._-]+)/([a-z0-9._-]+)/?$ ]] || return 1
  printf '%s/%s\n' "${BASH_REMATCH[5]}" "${BASH_REMATCH[6]%.git}"
}

# spl_wdel_repo_unshared <tenant> <slug>: checks 2 and 3 of spec 2.9, read live.
# software_projects holds no repository of its own (0266): it reaches one only
# through workspace_repos, so check 2 covers it; commit_human_time is read on
# top. "seen 0" means row level security hid the tables: refused, not passed.
spl_wdel_repo_unshared() {
  local out hits
  out="$(spl_via_proxy _spl_wdel_shared_sql "$1" "$2")" && [[ "$(grep -c '^wdel-end$' <<<"$out")" == 1 ]] ||
    { do_log "FATAL cannot read who else uses $2 ($ENV): nothing is erased"; return 1; }
  grep -qE '^wdel-seen [1-9][0-9]*$' <<<"$out" || { do_log "FATAL no workspace_repos row at all is readable ($ENV): a check that sees nothing proves nothing"; return 1; }
  hits="$(sed -n 's/^wdel-shared //p' <<<"$out" | awk '$2 != 0')"
  [[ "$(grep -c '^wdel-shared ' <<<"$out")" == 4 && -z "$hits" ]] ||
    { do_log "FATAL $2 is shared: other workspaces have rows of it: $(paste -sd' ' <<<"$hits")"; return 1; }
}

_spl_wdel_shared_sql() {
  spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v t="$1" -v s="$2" <<'SQL'
BEGIN READ ONLY;
SET LOCAL app.rls_scope = 'operator';
SELECT 'wdel-seen ' || count(*) FROM workspace_repos;
SELECT 'wdel-shared workspace_repos ' || count(*) FROM workspace_repos WHERE lower(repo_slug) = :'s' AND tenant_id <> :'t';
SELECT 'wdel-shared release_notes ' || count(*) FROM release_notes WHERE lower(repo_slug) = :'s' AND tenant_id <> :'t';
SELECT 'wdel-shared estate_deploys ' || count(*) FROM estate_deploys WHERE lower(repo_slug) = :'s' AND tenant_id <> :'t';
SELECT 'wdel-shared commit_human_time ' || count(*) FROM commit_human_time WHERE lower(repo_slug) = :'s' AND tenant_id <> :'t';
SELECT 'wdel-end';
COMMIT;
SQL
}

# spl_wdel_repo_slug <tenant> -> the slug of its recorded primary repository
# (check 4), nothing when the workspace has none; rc 1 when it must not be
# erased. Every check of spec 2.9 has passed when this prints a slug.
spl_wdel_repo_slug() {
  local t="$1" f row s
  { f="$(spl_wdel_state_file "$t" repos.json)" && [[ -s "$f" ]] || { do_log "FATAL no record of the repositories of '$t': run spl_wdel_repos_record before the hub rows go"; return 1; }
    jq -e 'type == "array"' "$f" >/dev/null 2>&1 || { do_log "FATAL $f is not readable"; return 1; }
    [[ "$(jq length "$f")" != 0 ]] || return 0
    row="$(jq -c '[.[] | select(.primary == true)] | if length == 1 then .[0] else empty end' "$f")"
    [[ -n "$row" ]] || { do_log "FATAL '$t' has repositories but not one primary: nothing is erased"; return 1; }
    s="$(jq -r .slug <<<"$row")"
    [[ "$(jq -r .provider <<<"$row")" == github && "$(spl_wdel_url_slug "$(jq -r .url <<<"$row")")" == "$s" ]] ||
      { do_log "FATAL $s is no GitHub repository at its recorded url: erase it by hand"; return 1; }
    spl_wdel_repo_protected "$s" && spl_wdel_repo_unshared "$t" "$s" || return 1
  } >&2
  printf '%s\n' "$s"
}

# spl_wdel_repo_down <tenant>: Phase 7. Erases the workspace's own GitHub
# repository after the four checks, only with DELETE_REPO=1, then reads a 404.
# A 404 before our own DELETE is refused: GitHub answers it for a repository the
# login may not see. gh's login needs the delete_repo scope.
spl_wdel_repo_down() {
  local t="$1" s sent out rc dry=1
  spl_wdel_refuse_protected "$t" || return 1
  if spl_dry_run; then :; else rc=$?; [[ $rc -eq 1 ]] || return 1; dry=0; spl_wdel_owner_go || return 1; fi
  s="$(spl_wdel_repo_slug "$t")" || return 1
  [[ -n "$s" ]] || { do_log "OK '$t' has no repository"; return 0; }
  [[ "${DELETE_REPO:-0}" == 1 ]] || { do_log "INFO $s is kept: DELETE_REPO=1 erases it"; return 0; }
  sent="$(spl_wdel_state_file "$t" repo-delete-sent)" || return 1
  out="$(spl_wdel_gh_name "$s")"; rc=$?
  if (( rc == 4 )) && [[ -r "$sent" && "$(<"$sent")" == "$s" ]]; then do_log "OK $s is gone from GitHub (404)"; return 0; fi
  (( rc == 0 )) || { do_log "FATAL $s was not read from GitHub (${out:-no answer}): nothing is erased"; return 1; }
  [[ "$out" == "$s" ]] || { do_log "FATAL $s now answers as $out (renamed or moved): nothing is erased"; return 1; }
  if (( dry )); then do_log "OK DRY_RUN would erase https://github.com/$s for good; the four checks passed"; return 0; fi
  (umask 077; printf '%s\n' "$s" >"$sent") || return 1
  out="$(gh api -X DELETE "repos/$s" 2>&1)" || { do_log "FATAL GitHub refused the erase of $s: ${out:0:300}"; return 1; }
  out="$(spl_wdel_gh_name "$s")"; rc=$?
  (( rc == 4 )) || { do_log "FATAL $s still answers after the erase: ${out:0:200}"; return 1; }
  do_log "OK $s is erased from GitHub (404)"
}

# spl_wdel_gh_name <slug> -> its full name on GitHub, lower case; rc 4 = 404,
# rc 1 = no answer (printed).
spl_wdel_gh_name() {
  local out
  if out="$(gh api "repos/$1" --jq .full_name 2>&1)"; then tr 'A-Z' 'a-z' <<<"$out"; return 0; fi
  printf '%s\n' "${out:0:200}"
  grep -q 'HTTP 404' <<<"$out" && return 4
  return 1
}

# spl_wdel_clones <slug> -> "<dir>\t<owner>" per clone or worktree of that repo
# on this box, worktrees first: a dir directly in SPL_ORG_DIR, or up to two
# levels in a worktree root, whose remotes are ALL that repository.
spl_wdel_clones() {
  local g d u urls x r kind
  local -a roots
  spl_run_paths || return 1
  IFS=: read -ra roots <<<"$SPL_WT_ROOTS"
  for kind in f d; do
    while IFS= read -r g; do
      d="${g%/.git}"
      u="$(stat -c %U -- "$d")" || return 1
      urls="$(spl_wdel_as "$u" git -C "$d" config --get-regexp '^remote\..*\.(url|pushurl)$' 2>/dev/null </dev/null | cut -d' ' -f2-)"
      [[ -n "$urls" ]] || continue
      while IFS= read -r x; do r="$(spl_wdel_url_slug "$x")"; [[ "$r" == "$1" ]] || continue 2; done <<<"$urls"
      printf '%s\t%s\n' "$d" "$u"
    done < <({ find "$SPL_ORG_DIR" -mindepth 2 -maxdepth 2 -name .git -type "$kind"
      find "${roots[@]}" -mindepth 2 -maxdepth 3 -name .git -type "$kind"; } 2>/dev/null | sort -u)
  done
}

# spl_wdel_clones_down <slug>: removes them from this box, then checks. The
# caller passed spl_wdel_repo_slug; the protected check runs again here.
spl_wdel_clones_down() {
  local s="$1" list d u rc here
  spl_wdel_repo_protected "$s" || return 1
  list="$(spl_wdel_clones "$s")" || { do_log "FATAL cannot list the clones of $s"; return 1; }
  [[ -n "$list" ]] || { do_log "OK no clone of $s on this box"; return 0; }
  if spl_dry_run; then
    do_log "INFO DRY_RUN would remove the clones of $s:"; cut -f1 <<<"$list" | sed 's/^/    /'; return 0
  else rc=$?; [[ $rc -eq 1 ]] || return 1; fi
  here="$(realpath -- "$APP_PATH")" || return 1
  while IFS=$'\t' read -r d u; do
    [[ "$here/" != "$(realpath -- "$d")/"* ]] || { do_log "FATAL $d holds this checkout: not removed"; return 1; }
    spl_wdel_as "$u" rm -rf --one-file-system -- "$d" </dev/null
  done <<<"$list"
  list="$(spl_wdel_clones "$s")" && [[ -z "$list" ]] || { do_log "FATAL clones of $s are left: $(cut -f1 <<<"$list" | paste -sd' ')"; return 3; }
  do_log "OK the clones of $s are off this box"
}
