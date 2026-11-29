#!/bin/bash
#------------------------------------------------------------------------------
# spl_workspace_baseline: what a seated workspace has (spec 158 section 7.1,
# row T15). ONE list in code: the drift check (do_spl_workspace_drift) reads
# it, and the create path and the backfill (row T12) are to read it too, so
# none of them can disagree about the baseline. A row added here applies to
# every workspace on the next drift run.
#
# One row per item, tab separated:
#   <item>  <spec>  <who acts>  <what holds on the baseline>
# <who acts>: "box" = the box the drift runs on repairs its own row (its desk
# pin, its role seat, its channel membership); another box's row is reported.
# "report" = always reported to the orchestrator, never repaired by the check.
#------------------------------------------------------------------------------
spl_workspace_baseline() {
  printf '%s\t%s\t%s\t%s\n' \
    fleet_seating 7.1.1 report 'fleet_seating true on a non-test workspace (the backfill flips it, never the check)' \
    notice 7.1.1 report 'the #public notice is posted (rdb 0173, hub/public_notice.go)' \
    pin 7.1.2 box 'each fleet desk box holds a live pin in the workspace (R1, row T9)' \
    seat 7.1.2 box 'each role seat (spl_role_seat 1..3, any vendor letter) is in the roster' \
    channel 7.1.3 box 'each rostered role seat is a member of every channel (R2, the dispatch subscribe)' \
    dispatch 7.1.4 report 'do_spl_dispatch_tenants prints the workspace (R3, row T10b)' \
    spool_version 7.1.5 report 'each fleet desk box reports the spool version of a master build or of the newest release (row T16)' \
    wui_pin 10.6 report 'box-wui holds a live pin (rows P1, P2: the hub pins its own key)' \
    host 10.5 report 'the web address is not stuck: not failed, not waiting past HOST_WAIT_LIMIT minutes'
}
