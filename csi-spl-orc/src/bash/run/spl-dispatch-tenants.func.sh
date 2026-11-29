#!/bin/bash
#------------------------------------------------------------------------------
# @description Print the workspaces the dispatcher and failover seats serve,
# @description one per line, sorted (spec 158 section 4.3 item 3a, row S5 =
# @description T10b, M13). Their brief names this command instead of a list
# @description do_spl_dispatch_setup rendered once, so a workspace seated or
# @description created after the setup is in it with no re-setup. The list:
# @description   - the fleet's workspaces at the hub (`spool fleet-workspaces`,
# @description     GET /v1/fleet/workspaces), signed by the operator
# @description     workspace's pinned desk on this box (TENANT_ID), and
# @description   - every workspace with a pinned desk of this box (the
# @description     DISPATCH_TENANTS default of the dispatch tick and setup).
# @description The hub unreachable, this box not listed for fleet seating, or no
# @description pinned operator desk here: the desk dirs alone, with a WARN on
# @description stderr, rc 0. Test workspaces (spl_test_workspace) and
# @description DISPATCH_SKIP_TENANTS are left out. No hub write, no desk dir written; it may rewrite the local merged env yaml and rebuild the box spool binary.
# @param ENV (required) - dev or prd
# @param TENANT_ID (optional) - the operator workspace whose desk signs the
# @param   hub list; default t1, as the desk-reconcile cron
# @param DESK_BOX (optional) - the desk box id, default spl_desk_box_default
# @param DISPATCH_SKIP_TENANTS (optional) - workspaces also left out, space-separated
# @example ENV=prd ./run -a do_spl_dispatch_tenants --quiet
#------------------------------------------------------------------------------
do_spl_dispatch_tenants() {
  spl_require_cloud_env || return 1
  local box="${DESK_BOX:-$(spl_desk_box_default)}" org_app state desks hub="" ws
  org_app="$(basename "$PROJ_PATH")"; org_app="${org_app%-orc}"
  hub="$(spl_dispatch_tenants_hub "$box")" ||
    do_log "WARN the fleet's workspace list was not read from the hub ($ENV): printing the pinned desks of $box only" >&2
  state="${SPL_STATE_DIR:-$HOME/.local/share/$org_app/cloud/$ENV}"
  desks="$(spl_dispatch_desk_tenants "$state" "$box")"
  # shellcheck disable=SC2086 # space- and newline-separated lists, split on purpose
  for ws in $desks $hub; do
    [[ "$ws" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "WARN '$ws' is not a workspace id: left out" >&2; continue; }
    spl_dispatch_tenant_skip "$ws" || printf '%s\n' "$ws"
  done | sort -u
}

# spl_dispatch_tenants_hub <box>: the workspace ids `spool fleet-workspaces`
# lists, one per line (its "pinned" column dropped); 1 with a WARN on stderr
# when there is no list to read. Every log line goes to stderr: the caller
# captures stdout.
spl_dispatch_tenants_hub() {
  local box="$1" op="${TENANT_ID:-t1}" od out
  do_spl_desk_cnf >&2 || return 1
  od="$(spl_desk_dir "$op" "$box" 2>/dev/null)" && [[ -s "$od/pinned" && -s "$od/keys/box-$box.key" ]] ||
    { do_log "WARN no pinned desk $box of the operator workspace $op ($ENV) readable as $(id -un): nothing signs the hub list" >&2; return 1; }
  spl_host_spool >&2 || return 1
  out="$(spl_desk_spool "$od" "$box" "$op" "$SPL_HUB_URL" -- fleet-workspaces)" ||
    { do_log "WARN spool fleet-workspaces as $box ($ENV) failed (its error is above)" >&2; return 1; }
  awk 'NF { print $1 }' <<<"$out"
}
