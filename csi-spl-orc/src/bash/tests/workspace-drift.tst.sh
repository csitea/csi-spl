#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_workspace_drift (spec 158 R6, rows T15 and T16, SPL-5034)
#          over planted facts, stub repair actions and a fake spool sender.
#          No hub, no DB, no spool binary. This box is box-a; the role seats
#          are c-001..c-003 (lease.conf), c-001 and c-002 live here.
#   1. dry run: the report, the PLAN repair and PLAN blocker lines; test and
#      system workspaces left out; nothing repaired, sent or written
#   2. planted drift: this box's own rows repaired (its missing channel
#      membership, its pin, a role seat live here), the rest in ONE blocker
#      to the orchestrator on task workspace-drift: fleet_seating off,
#      another box's pin and seat, a box one release behind (T16), a missing
#      box-wui pin, a stuck host
#   3. RED CONTROL: the same workspaces on the baseline send and repair nothing
#   4. a repair that did not hold is reported on the next run, once; after
#      WORKSPACE_DRIFT_REALERT every row is reported again
#   5. T16 alone: one release behind -> reported; on the newest -> nothing;
#      no host report -> reported
#   6. fleet mode: the lease held on another machine sends nothing, repairs
#   7. a failed send keeps the report for the next run (exit 1, no state)
#   8. item 4: checked once do_spl_dispatch_tenants exists, else said so
#   9. bad input is refused
#  10. the baseline lists items 1-5 plus the pin and the host (spec 7.1)
#  11. the desk-reconcile cron's drift step ships off (unset, 0, false);
#      only DESK_WORKSPACE_DRIFT=1 runs it with DRY_RUN=0, after the tick
#  12. spl_workspace_baseline drives the run (R7 W1): an item off the list
#      is not checked, a "report" item is never repaired, an item with no
#      check is itself reported
#  13. `system` is exempt from the box-wui pin only (10.6 item 4)
#  14. SPL-8731: a role seat's other vendor letter (a-001 for c-001,
#      spl_role_seat_ids) is that seat: its missing channel membership is
#      neither reported nor repaired, on this box or another
#  15. SPL-8731: the blocker is sent as the caller's proven id (a run from
#      c-003's window sends --from c-003; spool-send refuses any other), a
#      cron job (no proven id) as the recipient; a refused send logs
#      spool-send's own error lines, not a bare WARN
#  16. SPL-8731 R7 W1: an alias row is dropped only while its (workspace, box)
#      rosters another id of that number that is a member of the channel: a
#      sole g-003@box-b (another box) or a sole a-001@box-a (this box, no
#      c-001 row) missing #lobby is reported or repaired; both ids of a
#      number missing it are both reported
#  17. SPL-7916: a workspace a box's never_workspaces lists: its missing pin
#      there is no drift, and this box does not seat a role agent in it; the
#      operator workspace is exempt; limits that do not read repair nothing,
#      with one WARN; another box's missing pin is still reported
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
# this box's private overlay, with no box_pick section: no limit of its own
export SPL_PRIVATE_CNF="$T/ov.yaml"; echo 'workspaces:' >"$SPL_PRIVATE_CNF"

S="$T/spool"
mkdir -p "$S/dispatch"
printf 'LEASE_ORCH=c-001\nLEASE_MASTER=c-002\nLEASE_FAILOVER=c-003\nLEASE_TENANT=op\n' >"$S/dispatch/lease.conf"
cat >"$T/send.sh" <<'EOF'
#!/usr/bin/env bash
to="" kind="" task="" body="" from=""
while [ $# -gt 0 ]; do case "$1" in --from) from="$2"; shift 2 ;; --to) to="$2"; shift 2 ;; --kind) kind="$2"; shift 2 ;; --task) task="$2"; shift 2 ;; --body-file) body="$2"; shift 2 ;; *) shift ;; esac; done
[ -e "$SEND_LOG.fail" ] && { cat "$SEND_LOG.fail" >&2; exit 11; }
echo "$from" >>"$SEND_LOG.from"
{ echo "TO $to $kind $task"; cat "$body"; echo "END"; } >>"$SEND_LOG"
EOF
chmod +x "$T/send.sh"

# facts on the baseline: two fleet workspaces, two fleet desk boxes
tab() { local IFS=$'\t'; echo "$*"; }
base() {
  tab ws ws-a t t t; tab ws ws-b t t t; tab ws e2e f f f; tab ws system t t f
  tab fbox box-a; tab fbox box-b
  local w
  for w in ws-a ws-b system; do
    tab pin "$w" box-a; tab pin "$w" box-b
    tab seat "$w" box-a c-001; tab seat "$w" box-a c-002; tab seat "$w" box-b g-003
  done
  tab host ws-b pending 5
  tab ver box-a 1.1.3; tab ver box-b 1.1.3
}
base >"$T/green"
# planted drift: own (box-a) channel, pin and live seat; the rest reported
base | grep -vxF -e "$(tab pin ws-a box-a)" -e "$(tab pin ws-b box-b)" -e "$(tab seat ws-a box-a c-002)" \
  -e "$(tab seat ws-b box-b g-003)" -e "$(tab ver box-b 1.1.3)" -e "$(tab ws ws-b t t t)" >"$T/red"
{ tab ws ws-b t t f; tab ws ws-c f t t; tab nosub ws-a lobby c-001 box-a; tab host ws-a failed 90; tab ver box-b 1.1.2
  tab nosub e2e lobby c-001 box-a; } >>"$T/red"

drift() {
  env SPOOL_TEST=1 PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/noapp" SPOOL_ROOT="$S" ENV=prd SEND_LOG="$T/sent" WORKSPACE_DRIFT_SEND="$T/send.sh" \
    DESK_BOX=box-a LEASE_MACHINE=box-a WORKSPACE_DRIFT_RELEASES="1.1.3 4.9.7" REPAIR_LOG="$T/repairs" HOME="$T/home" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-workspace-drift.func.sh"
    spl_desk_fleet_role_seats() { printf "c-001\nc-002\n"; }
    do_spl_desk_fleet_seat() { echo "fleet_seat TENANT_ID=$TENANT_ID DRY_RUN=$DRY_RUN" >>"$REPAIR_LOG"; }
    do_spl_desk_up() { echo "desk_up $TENANT_ID $DESK_BOX $DESK_AGENT $DESK_PIN_MODE op=$DESK_FLEET_OP_TENANT" >>"$REPAIR_LOG"; }
    do_spl_dispatch_subscribe() { echo "subscribe DRY_RUN=$DRY_RUN" >>"$REPAIR_LOG"; }
    [[ -n "${DT_LIST:-}" ]] && do_spl_dispatch_tenants() { echo "$DT_LIST"; }
    [[ -n "${DT_FAIL:-}" ]] && do_spl_dispatch_tenants() { return 1; }
    [[ -n "${BASELINE_FILE:-}" ]] && spl_workspace_baseline() { cat "$BASELINE_FILE"; }
    [[ -n "${PROVEN_ID:-}" ]] && spl_asks_proven_id() { echo "$PROVEN_ID"; }
    do_spl_workspace_drift'
}
sent() { grep -c '^TO c-001 blocker workspace-drift$' "$T/sent" 2>/dev/null || echo 0; }
reset() { rm -f "$T/sent" "$T/sent.from" "$T/repairs" "$S/dispatch/workspace-drift.state"; }

# --- 1. dry run ------------------------------------------------------------------
drift WORKSPACE_DRIFT_ROWS_FILE="$T/red" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -qxF 'PLAN repair channel ws-a c-001@box-a: not a member of #lobby' "$T/o" &&
  grep -q '^PLAN blocker to c-001: 6 row(s)' "$T/o" && ! grep -qE '\| (e2e|system) \|' "$T/o" &&
  [[ ! -e "$T/sent" && ! -e "$T/repairs" && ! -e "$S/dispatch/workspace-drift.state" ]] &&
  pass "1. dry run: report and plan, test and system workspaces left out, nothing repaired, sent or written" ||
  fail "1. dry: rc=$rc $(cat "$T/o")"

# --- 2. planted drift --------------------------------------------------------------
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" >"$T/o" 2>&1; rc=$?
want_sent=(
  '| fleet_seating | ws-c | - | fleet_seating is false |'
  '| pin | ws-b | box-b | no live pin |'
  '| seat | ws-b | c-003 | role seat in no roster row |'
  '| spool_version | - | box-b | spool 1.1.2, current: 1.1.3 4.9.7 |'
  '| wui_pin | ws-b | box-wui | no live box-wui pin |'
  '| host | ws-a | - | tenant_hosts failed since 90 min |'
  '| host | ws-b | - | tenant_hosts pending since 5 min |'
)
miss=""
for l in "${want_sent[@]:0:6}"; do grep -qxF -- "$l" "$T/sent" 2>/dev/null || miss+=" [$l]"; done
grep -qF -- "${want_sent[6]}" "$T/sent" 2>/dev/null && miss+=" [pending under the limit was reported]"
grep -qE '^\| (channel|pin \| ws-a \| box-a|seat \| ws-a)' "$T/sent" 2>/dev/null && miss+=" [an own row was reported]"
[[ $rc -eq 0 && "$(sent)" == 1 && -z "$miss" ]] &&
  pass "2. planted drift: ONE blocker to c-001 on task workspace-drift with the 6 rows this box does not own" ||
  fail "2. report: rc=$rc sent=$(sent) missing:$miss $(cat "$T/o")"
grep -qxF 'subscribe DRY_RUN=0' "$T/repairs" && grep -qxF 'fleet_seat TENANT_ID=op DRY_RUN=0' "$T/repairs" &&
  grep -qxF 'desk_up ws-a box-a c-002 fleet op=op' "$T/repairs" && [[ "$(wc -l <"$T/repairs")" == 3 ]] &&
  pass "2. this box's own rows repaired: channel (subscribe), pin (fleet seat), live role seat (desk up)" ||
  fail "2. repairs: $(cat "$T/repairs" 2>/dev/null)"

# --- 3. RED CONTROL: on the baseline -------------------------------------------------
reset
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/green" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/sent" && ! -e "$T/repairs" ]] && grep -q '^none$' "$T/o" &&
  pass "3. control: the same workspaces on the baseline send and repair nothing" || fail "3. control: rc=$rc $(cat "$T/o")"

# --- 4. a repair that did not hold; re-alert ------------------------------------------
reset
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" >/dev/null 2>&1
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" >"$T/o" 2>&1; rc=$?
tail -n +"$(grep -n '^TO ' "$T/sent" | sed -n '2s/:.*//p')" "$T/sent" >"$T/second" 2>/dev/null
[[ $rc -eq 0 && "$(sent)" == 2 && "$(grep -c 'did not hold' "$T/second")" == 3 ]] && ! grep -qF '| fleet_seating |' "$T/second" &&
  [[ "$(wc -l <"$T/repairs")" == 3 ]] &&
  pass "4. the next run reports the 3 own rows whose repair did not hold, nothing else, and repairs nothing again" ||
  fail "4. not held: rc=$rc sent=$(sent) $(cat "$T/second" 2>/dev/null)"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" >/dev/null 2>&1
[[ "$(sent)" == 2 ]] && pass "4. unchanged rows are not reported again within the hour" || fail "4. dedup: sent=$(sent)"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" WORKSPACE_DRIFT_NOW=$(( $(date +%s) + 3600 )) >/dev/null 2>&1
[[ "$(sent)" == 3 ]] && [[ "$(awk '/^TO /{n++} n==3' "$T/sent" | grep -c '^| ')" == 10 ]] &&
  pass "4. after WORKSPACE_DRIFT_REALERT all 9 rows are reported again" || fail "4. realert: sent=$(sent)"

# --- 5. T16: the spool version ---------------------------------------------------------
reset
sed "s/^ver\tbox-b\t1.1.3$/ver\tbox-b\t1.1.2/" "$T/green" >"$T/behind"
drift DRY_RUN=0 WORKSPACE_DRIFT_ROWS_FILE="$T/behind" >"$T/o" 2>&1
[[ "$(sent)" == 1 && "$(grep -c '^| ' "$T/sent")" == 2 ]] && grep -qxF '| spool_version | - | box-b | spool 1.1.2, current: 1.1.3 4.9.7 |' "$T/sent" &&
  pass "5. T16: a desk box one release behind is reported" || fail "5. behind: $(cat "$T/sent" 2>/dev/null) $(cat "$T/o")"
reset
sed "s/^ver\tbox-b\t1.1.3$/ver\tbox-b\t4.9.7/" "$T/green" >"$T/newest"
drift DRY_RUN=0 WORKSPACE_DRIFT_ROWS_FILE="$T/newest" >"$T/o" 2>&1
[[ ! -e "$T/sent" ]] && grep -q '^none$' "$T/o" && pass "5. T16 control: a box on the newest release reports nothing" ||
  fail "5. newest: $(cat "$T/o")"
reset
grep -v $'^ver\tbox-b' "$T/green" >"$T/noreport"
drift DRY_RUN=0 WORKSPACE_DRIFT_ROWS_FILE="$T/noreport" >"$T/o" 2>&1
grep -qxF '| spool_version | - | box-b | no host report |' "$T/sent" 2>/dev/null &&
  pass "5. T16: a fleet desk box with no host report is reported" || fail "5. no report: $(cat "$T/o")"

# --- 6. fleet mode: lease on another machine -----------------------------------------------
reset
printf 'c-001@far %s\n' "$(date +%s)" >"$S/dispatch/lease"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/sent" && "$(wc -l <"$T/repairs" 2>/dev/null)" == 3 ]] && grep -q 'reports nothing' "$T/o" &&
  pass "6. the lease held on another machine: nothing sent, this box's own rows still repaired" ||
  fail "6. fleet: rc=$rc $(cat "$T/o")"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" LEASE_MACHINE=far >/dev/null 2>&1
[[ "$(sent)" == 1 ]] && pass "6. the holder's machine sends the rows the other box left unstamped" || fail "6. holder: sent=$(sent)"
rm -f "$S/dispatch/lease"

# --- 7. a failed send ---------------------------------------------------------------------
reset; touch "$T/sent.fail"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" >"$T/o" 2>&1; rc=$?
rm -f "$T/sent.fail"
[[ $rc -ne 0 && ! -e "$S/dispatch/workspace-drift.state" ]] && grep -q 'repeats on the next run' "$T/o" &&
  pass "7. a failed send: exit 1, no memory, the report repeats" || fail "7. fail: rc=$rc $(cat "$T/o")"

# --- 8. item 4: do_spl_dispatch_tenants -------------------------------------------------------
reset
drift WORKSPACE_DRIFT_ROWS_FILE="$T/green" >"$T/o" 2>&1
grep -q 'item dispatch (7.1.4) not checked: do_spl_dispatch_tenants is absent' "$T/o" && grep -q '^none$' "$T/o" &&
  pass "8. no do_spl_dispatch_tenants yet: item 4 says it is not checked" || fail "8. absent: $(cat "$T/o")"
drift WORKSPACE_DRIFT_ROWS_FILE="$T/green" DT_LIST="ws-a op" >"$T/o" 2>&1
grep -qxF '| dispatch | ws-b | - | not printed by do_spl_dispatch_tenants |' "$T/o" && ! grep -q '| dispatch | ws-a ' "$T/o" &&
  pass "8. with do_spl_dispatch_tenants: a workspace it does not print is reported" || fail "8. present: $(cat "$T/o")"
drift WORKSPACE_DRIFT_ROWS_FILE="$T/green" DT_FAIL=1 >"$T/o" 2>&1
grep -q 'not checked: do_spl_dispatch_tenants is absent, failed or printed nothing' "$T/o" && grep -q '^none$' "$T/o" &&
  pass "8. do_spl_dispatch_tenants failing with no output: item 4 not checked, no workspace reported (R7 N3)" || fail "8. failed list: $(cat "$T/o")"

# --- 9. bad input -----------------------------------------------------------------------------
for bad in ENV=qa WORKSPACE_DRIFT_REALERT=0 HOST_WAIT_LIMIT=x DRY_RUN=2 DESK_BOX=Bad_Box; do
  drift WORKSPACE_DRIFT_ROWS_FILE="$T/red" "$bad" >"$T/o" 2>&1 && fail "9. $bad accepted" || pass "9. $bad refused"
done

# --- 10. the baseline list ----------------------------------------------------------------------
items=$(bash -c "source '$PROJ_ROOT/src/bash/run/spl-workspace-baseline.func.sh'; spl_workspace_baseline" | cut -f1 | tr '\n' ' ')
[[ "$items" == "fleet_seating notice pin seat channel dispatch spool_version wui_pin host " ]] &&
  pass "10. spl_workspace_baseline lists items 1-5 plus the box-wui pin and the host" || fail "10. items: $items"

# --- 11. the cron step ---------------------------------------------------------------------------
CRON="$PROJ_ROOT/src/bash/scripts/desk-reconcile-cron.sh"
block=$(awk '/^if \[ "\$\{DESK_WORKSPACE_DRIFT:-/{on=1} on{print} on && /^fi$/{exit}' "$CRON")
FORC="$T/fake-orc"; mkdir -p "$FORC"
printf '#!/bin/bash\necho "run $* ENV=$ENV TENANT_ID=$TENANT_ID DRY_RUN=$DRY_RUN" >>"%s"\n' "$T/cron-calls" >"$FORC/run"
chmod +x "$FORC/run"
cron_drift() {
  : >"$T/cron-calls"
  ( unset DESK_WORKSPACE_DRIFT; [[ "$1" != unset ]] && export DESK_WORKSPACE_DRIFT="$1"
    # shellcheck disable=SC2034 # read by the eval'd cron block
    ORC="$FORC" ENV_NAME=prd TENANT=t1 rc=0; say() { :; }
    eval "$block" ) >/dev/null 2>&1
  cat "$T/cron-calls"
}
[[ -n "$block" && -z "$(cron_drift unset)" && -z "$(cron_drift 0)" && -z "$(cron_drift false)" ]] &&
  pass "11. the cron's drift step ships off: DESK_WORKSPACE_DRIFT unset, 0 or false runs nothing" ||
  fail "11. cron drift step ran when off: unset='$(cron_drift unset)' 0='$(cron_drift 0)' false='$(cron_drift false)'"
[[ "$(cron_drift 1)" == "run -a do_spl_workspace_drift ENV=prd TENANT_ID=t1 DRY_RUN=0" ]] &&
  pass "11. DESK_WORKSPACE_DRIFT=1 runs do_spl_workspace_drift (DRY_RUN=0)" || fail "11. on: '$(cron_drift 1)'"
drift_ln=$(grep -n 'run -a do_spl_workspace_drift' "$CRON" | sed -n '1s/:.*//p')
tick_ln=$(grep -n 'run -a do_spl_dispatch_tick' "$CRON" | sed -n '1s/:.*//p')
[[ -n "$drift_ln" && -n "$tick_ln" && "$drift_ln" -gt "$tick_ln" ]] &&
  pass "11. …after the dispatch tick, so it judges what the tick left" || fail "11. order: drift $drift_ln, tick $tick_ln"

# --- 12. the baseline list drives the run (R7 W1) ---------------------------------------
BL=$(bash -c "source '$PROJ_ROOT/src/bash/run/spl-workspace-baseline.func.sh'; spl_workspace_baseline")
reset
grep -v $'^host\t' <<<"$BL" >"$T/bl-nohost"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" BASELINE_FILE="$T/bl-nohost" >"$T/o" 2>&1
[[ "$(sent)" == 1 ]] && ! grep -q '^| host |' "$T/sent" && grep -q '^| pin | ws-b |' "$T/sent" &&
  pass "12. host taken off the list: the stuck host is no longer checked, the other rows still are" || fail "12. no host: $(cat "$T/sent" 2>/dev/null)"
reset
awk -F'\t' -v OFS='\t' '$1 == "pin" { $3 = "report" } 1' <<<"$BL" >"$T/bl-pinreport"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" BASELINE_FILE="$T/bl-pinreport" >"$T/o" 2>&1
grep -qxF '| pin | ws-a | box-a | no live pin |' "$T/sent" 2>/dev/null && ! grep -q '^fleet_seat' "$T/repairs" && grep -qxF 'subscribe DRY_RUN=0' "$T/repairs" &&
  pass "12. pin marked report on the list: this box's own pin is reported, not repaired" || fail "12. pin report: $(cat "$T/repairs" 2>/dev/null) $(cat "$T/o")"
reset
{ printf '%s\n' "$BL"; printf 'docs_bucket\t10.1\treport\tthe workspace Docs answers 200\n'; } >"$T/bl-new"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/green" BASELINE_FILE="$T/bl-new" >"$T/o" 2>&1
grep -qxF '| baseline | - | docs_bucket | item on spl_workspace_baseline with no check in do_spl_workspace_drift |' "$T/sent" 2>/dev/null &&
  pass "12. an item added to the list with no check is reported on the next run" || fail "12. new item: $(cat "$T/o")"

# --- 13. system: exempt from the box-wui pin only -------------------------------------------
reset
sed $'s/^ws\tsystem\tt\tt\tf$/ws\tsystem\tf\tt\tf/' "$T/green" >"$T/sys"
drift WORKSPACE_DRIFT_ROWS_FILE="$T/sys" >"$T/o" 2>&1
grep -qxF '| fleet_seating | system | - | fleet_seating is false |' "$T/o" && ! grep -q '| wui_pin | system ' "$T/o" &&
  pass "13. system: no box-wui pin row, its other items checked (R7 N8)" || fail "13. system: $(cat "$T/o")"

# --- 14. a role seat's other vendor letter is that seat (SPL-8731) -------------------
reset
{ cat "$T/green"; tab seat ws-a box-a a-001; tab seat ws-a box-b a-003; tab nosub ws-a lobby a-001 box-a; tab nosub ws-b lobby a-003 box-b
  tab nosub ws-a devel g-002 box-a; } >"$T/alias"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/alias" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/sent" && ! -e "$T/repairs" ]] && grep -q '^none$' "$T/o" &&
  pass "14. a-001 / a-003 / g-002 rows (role seats' other letters): not reported, not repaired" || fail "14. alias: rc=$rc $(cat "$T/o")"
reset
{ cat "$T/green"; tab nosub ws-a lobby c-001 box-b; } >"$T/seatrow"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/seatrow" >"$T/o" 2>&1
grep -qxF '| channel | ws-a | c-001@box-b | not a member of #lobby |' "$T/sent" 2>/dev/null &&
  pass "14. control: the role seat's own row (c-001 on another box) is still reported" || fail "14. control: $(cat "$T/o")"

# --- 16. a sole alias missing a channel is reported (SPL-8731 R7 W1) ---------------------
# the brief's own rows: g-003 is the only seat 003 on box-b, no c-003 there
reset
{ tab ws ws-a t t t; tab fbox box-a; tab fbox box-b; tab pin ws-a box-a; tab pin ws-a box-b
  tab seat ws-a box-a c-001; tab seat ws-a box-a c-002; tab seat ws-a box-b g-003
  tab nosub ws-a lobby g-003 box-b; tab ver box-a 1.1.3; tab ver box-b 1.1.3; } >"$T/sole3"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/sole3" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -qxF '| channel | ws-a | g-003@box-b | not a member of #lobby |' "$T/sent" 2>/dev/null &&
  pass "16. a sole g-003@box-b (no c-003 there) missing #lobby is reported" || fail "16. sole g-003: rc=$rc $(cat "$T/o")"
# this box: the workspace rosters a-001 only (no c-001 row) -> repaired here
reset
{ cat "$T/green"; tab seat ws-c box-a a-001; tab seat ws-c box-a c-002; tab seat ws-c box-b g-003
  tab ws ws-c t t t; tab pin ws-c box-a; tab pin ws-c box-b; tab nosub ws-c lobby a-001 box-a; } >"$T/sole1"
drift WORKSPACE_DRIFT_ROWS_FILE="$T/sole1" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -qxF 'PLAN repair channel ws-c a-001@box-a: not a member of #lobby' "$T/o" &&
  pass "16. a sole a-001@box-a (no c-001 row) missing #lobby is planned for repair" || fail "16. sole a-001: rc=$rc $(cat "$T/o")"
# both ids of seat 003 on box-b miss #lobby: neither covers the other
reset
{ cat "$T/green"; tab seat ws-a box-b c-003; tab nosub ws-a lobby g-003 box-b; tab nosub ws-a lobby c-003 box-b; } >"$T/both3"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/both3" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -qxF '| channel | ws-a | g-003@box-b | not a member of #lobby |' "$T/sent" 2>/dev/null &&
  grep -qxF '| channel | ws-a | c-003@box-b | not a member of #lobby |' "$T/sent" 2>/dev/null &&
  pass "16. c-003 and g-003 on box-b both missing #lobby: both reported" || fail "16. both 003: rc=$rc $(cat "$T/o")"
# control: covered, c-003 on box-b IS a member of #lobby -> g-003's row stays dropped
reset
{ cat "$T/green"; tab seat ws-a box-b c-003; tab nosub ws-a lobby g-003 box-b; } >"$T/cov3"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/cov3" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/sent" && ! -e "$T/repairs" ]] && grep -q '^none$' "$T/o" &&
  pass "16. control: g-003@box-b covered by a subscribed c-003@box-b stays dropped" || fail "16. covered: rc=$rc $(cat "$T/o")"

# --- 15. the sender, and a refused send (SPL-8731) -------------------------------------
reset
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" PROVEN_ID=c-003 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(sent)" == 1 && "$(cat "$T/sent.from" 2>/dev/null)" == c-003 ]] &&
  pass "15. run from c-003's window: the blocker goes to c-001 --from c-003 (the id spool-send accepts)" ||
  fail "15. from: rc=$rc from='$(cat "$T/sent.from" 2>/dev/null)' $(cat "$T/o")"
reset
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" >"$T/o" 2>&1
[[ "$(cat "$T/sent.from" 2>/dev/null)" == c-001 ]] &&
  pass "15. a cron job (no proven id): --from the recipient, as before" || fail "15. cron from: '$(cat "$T/sent.from" 2>/dev/null)'"
reset
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" WORKSPACE_DRIFT_FROM=c-009 PROVEN_ID=c-003 >"$T/o" 2>&1
[[ "$(cat "$T/sent.from" 2>/dev/null)" == c-009 ]] &&
  pass "15. WORKSPACE_DRIFT_FROM still wins" || fail "15. explicit from: '$(cat "$T/sent.from" 2>/dev/null)'"
reset
REFUSAL="ERROR: --from c-001 is not this caller's own id: this caller is c-003 (by its pane); a sender sends only as itself, seats included (SPL-3654, SPL-7850). Send --from c-003. Nothing was sent."
echo "$REFUSAL" >"$T/sent.fail"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" >"$T/o" 2>&1; rc=$?
rm -f "$T/sent.fail"
[[ $rc -ne 0 ]] && grep -qxF "WARN spool-send: $REFUSAL" "$T/o" && grep -qxF 'WARN could not send the drift report from c-001 to c-001: spool-send exit 11' "$T/o" &&
  pass "15. a refused send logs spool-send's exit code and its own error line" || fail "15. refusal: rc=$rc $(cat "$T/o")"
reset
: >"$T/sent.fail"
drift DRY_RUN=0 TENANT_ID=op WORKSPACE_DRIFT_ROWS_FILE="$T/red" >"$T/o" 2>&1; rc=$?
rm -f "$T/sent.fail"
[[ $rc -ne 0 ]] && grep -qxF 'WARN spool-send: (no error line)' "$T/o" &&
  pass "15. a send that fails with no stderr says so" || fail "15. silent fail: rc=$rc $(cat "$T/o")"

# --- 17. never_workspaces (SPL-7916) ----------------------------------------------------
# ws-x has no pin and no role seat anywhere; box-a (this box) never runs it
{ cat "$T/green"; tab ws ws-x t t t; tab pin ws-x box-b; } >"$T/neverx"
never() { printf 'env:\n  box:\n    pick:\n      per_box: %s\n' "$1" >"$T/limits.yaml"; reset
  drift DRY_RUN=0 TENANT_ID="${2:-op}" BOX_PICK_CNF="${LIMITS:-$T/limits.yaml}" SPL_PRIVATE_CNF="${OVL:-$SPL_PRIVATE_CNF}" SPL_PRIVATE_WARN=0 WORKSPACE_DRIFT_ROWS_FILE="$T/neverx" >"$T/o" 2>&1; }
never '{box-a: {never_workspaces: [ws-x]}}'
[[ ! -e "$T/repairs" ]] && ! grep -q '^| pin |' "$T/o" && grep -qxF '| seat | ws-x | c-001 | role seat in no roster row |' "$T/sent" &&
  pass "17. a listed workspace: no pin row, nothing seated here, the missing role seat reported" || fail "17. listed: $(cat "$T/repairs" 2>/dev/null) $(cat "$T/o")"
never '{box-b: {never_workspaces: [ws-x]}}'
grep -qxF 'fleet_seat TENANT_ID=op DRY_RUN=0' "$T/repairs" && grep -qxF 'desk_up ws-x box-a c-001 fleet op=op' "$T/repairs" &&
  pass "17. CONTROL another box's list: this box repairs its pin and its seats" || fail "17. other box: $(cat "$T/o")"
never '{box-a: {never_workspaces: [ws-x]}}' ws-x
grep -q '^desk_up ws-x box-a c-001 ' "$T/repairs" && grep -q '^| pin | ws-x | box-a |' "$T/o" &&
  pass "17. the operator workspace itself is exempt" || fail "17. operator: $(cat "$T/o")"
never '{box-a: {never_workspaces: ws-x}}'
unread() { [[ ! -e "$T/repairs" && "$(grep -c '^WARN the limits of box-a do not read: no pin and no seat is repaired here' "$T/o")" == 1 ]] &&
  grep -qxF '| pin | ws-x | box-a | no live pin |' "$T/sent" &&
  pass "17. limits that do not read ($1): the rows are reported, nothing is repaired, one WARN" || fail "17. unread ($1): $(cat "$T/repairs" 2>/dev/null) $(cat "$T/o")"; }
unread "a bad entry"
never '[box-a]'; unread "not a map"
LIMITS="$T/no-such.yaml" never '{}'; unread "no file"
OVL="$T/none" never '{}'; unread "no private overlay"
[[ "$(grep -c '^| pin |' "$T/o")" == 1 ]] && pass "17. ...and only the workspace with no pin is a pin row, not every one" || fail "17. pin rows: $(cat "$T/o")"
never '{box-b: {never_workspaces: ws-x}}'
grep -q '^desk_up ws-x box-a c-001 ' "$T/repairs" && ! grep -q '^WARN the limits' "$T/o" &&
  pass "17. CONTROL only another box's limits do not read: this box repairs, no WARN" || fail "17. other box unread: $(cat "$T/o")"
grep -vxF "$(tab pin ws-x box-b)" "$T/neverx" >"$T/neverx2" && mv "$T/neverx2" "$T/neverx"
never '{box-a: {never_workspaces: [ws-x]}}'
grep -qxF '| pin | ws-x | box-b | no live pin |' "$T/sent" && ! grep -q '^| pin | ws-x | box-a' "$T/o" &&
  pass "17. box-a kept out: the missing pin of box-b there still alerts" || fail "17. box-b unpinned: $(cat "$T/o")"

echo
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
