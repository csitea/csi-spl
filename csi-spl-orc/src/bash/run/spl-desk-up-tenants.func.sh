#!/bin/bash
#------------------------------------------------------------------------------
# @description Keep the desk of EVERY tenant on this box up, not only the main
# @description one the reconcile cron names. The cron ran do_spl_desk_up_all
# @description for one tenant (t1), so a customer tenant's sidecar that died
# @description stayed dead: on prd 2026-09-27 the csi-rel sidecar stopped at
# @description 11:47:54Z and a person's post waited queued until a new agent
# @description was seated at 12:28:12Z (SPL-1004; owner answer "a", csi-rel
# @description topic 39e4d87a: the cron covers the sidecars of all tenants).
# @description For each tenant dir under $SPL_STATE_DIR/desk that has DESK_BOX,
# @description except the ones in DESK_SKIP_TENANTS, it runs do_spl_desk_up_all
# @description with DESK_SEATED_ONLY=1 (re-seat the live agents already seated
# @description there, which restarts a dead or stale sidecar; never seat a new
# @description one), DESK_RETIRE=0 (a customer desk keeps its dirs) and
# @description DESK_HUB_CHECK=0 (the roster probe account is a t1 member; a
# @description stranded socket is the sidecar's own session probe's job). A seat
# @description muted by hand (.no-poke) stays muted, except an orchestrator or
# @description dispatcher seat (lease.conf), which is un-muted on every pass.
# @description A test or readiness workspace's desk (spl_desk_test_tenant: the
# @description throwaway ids rdy-<8 hex>, e2e-<6+> and seed-<name>) is skipped
# @description with one SKIP line: its run seats it for its own length, and
# @description the reconcile kept two dev rdy- desks up for 3 days after their
# @description workspaces were deleted (SPL-7184).
# @description Prints one line per tenant. Dry run unless DRY_RUN=0.
# @param ENV (required) - dev or prd
# @param DESK_BOX (optional) - default box-desk
# @param DESK_SKIP_TENANTS (optional) - space-separated tenant slugs to leave
# @param   out, e.g. the main tenant the cron has just reconciled
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd DESK_SKIP_TENANTS=t1 DRY_RUN=0 ./run -a do_spl_desk_up_tenants
#------------------------------------------------------------------------------
do_spl_desk_up_tenants() {
  # spec 108 3.5 / owner Q2: the multi-workspace desk is operator-only
  local claim; claim="$(spl_box_ws_claim)"
  [[ -z "$claim" ]] || { do_log "FATAL this box belongs to workspace '$claim' alone: the multi-workspace desk runs on operator boxes only"; return 1; }
  # shellcheck disable=SC2034 # read by spl_desk_once, here and in each desk below
  local -A SPL_DESK_ONCE=()
  spl_desk_once do_spl_cloud_cnf || return 1
  local dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local box="${DESK_BOX:-$(spl_desk_box_default)}" skip=" ${DESK_SKIP_TENANTS:-} " t dir rc=0 n=0 mv
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$box" != box-wui ]] || { do_log "FATAL DESK_BOX '$box' is not a box id (box-wui is reserved)"; return 1; }
  while IFS= read -r -u 9 dir; do
    dir="${dir%"$box"/spool}"; t="${dir%/}"; t="${t##*/}"
    [[ "$t" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && -d "$dir$box/spool" ]] || continue
    [[ "$skip" == *" $t "* ]] && continue
    spl_desk_test_tenant "$t" && { do_log "SKIP $t: test/readiness desk"; continue; }
    # SPL-4699: a desk do_spl_desk_move gave to another user is that user's
    # (a stub under this root must not be seated, keyed or offered a pin)
    if mv="$(spl_desk_moved_to "$t" "$box")"; then
      spl_desk_moved_note "$t" "$box" "${mv%%$'\t'*}" "${mv#*$'\t'}"; continue
    fi
    n=$((n + 1))
    # Each desk below runs in a subshell: what its seats need is resolved here
    # once (spl_desk_once), when it has a seat at all. A failure is not
    # remembered: each desk tries it again.
    (( dry )) || ! compgen -G "$dir$box/spool/*-[0-9]*" >/dev/null || { TENANT_ID="$t" spl_desk_once do_spl_desk_cnf && spl_desk_once spl_host_spool; } >/dev/null || true
    if ( TENANT_ID="$t" DESK_BOX="$box" DESK_SEATED_ONLY=1 DESK_RETIRE=0 DESK_HUB_CHECK=0 \
         DRY_RUN="$( ((dry)) && echo 1 || echo 0)" do_spl_desk_up_all ); then
      do_log "INFO desk of $t: reconciled"
    else
      rc=1; do_log "FAIL desk of $t: do_spl_desk_up_all failed"
    fi
  done 9< <(spl_desk_glob "*/$box/spool")
  do_log "OK reconciled the desks of $n tenant(s) other than:${skip% }"
  return "$rc"
}
