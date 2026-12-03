#!/bin/bash
# spl_desk_test_tenant <tenant>: 0 when <tenant> is a throwaway workspace id a
# test or readiness run mints: rdy-<8 hex> (the workspace readiness e2e, spec
# 158 row E1), e2e-<6+ chars> (_lhe2e_tenant_ok, do_spl_local_hub_e2e) and
# seed-<name> (do_spl_search_seed, the channel move rehearsal seed). The prd
# workspace named plain "e2e" is not one. do_spl_desk_up_tenants does not
# keep such a desk up and do_spl_agent_invites_drop does not dial it (SPL-7184):
# its run deletes the workspace, so the desk outlives it on the box.
spl_desk_test_tenant() {
  [[ "$1" =~ ^(rdy-[0-9a-f]{8}|e2e-[a-z0-9]{6,}|seed-[a-z0-9-]{1,26})$ ]]
}
