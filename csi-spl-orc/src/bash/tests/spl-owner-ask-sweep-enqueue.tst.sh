#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_owner_ask_sweep_enqueue (spec 193 4.7 O2, row B7): an
#          answered owner message never stays with neither a queued ask nor
#          a blocking question.
#   1. RED CONTROL: an answered message with an open question is an ASK even
#      when it has a placement and a class (the question blocks the order):
#      the poll form and its issue's needs-owner call; never enqueued
#   2. SKIP: not answered, ask queued or placing, issue done or diss, issue
#      already needs-owner
#   3. ORDER: a clear order with a placement and a class prints the
#      do_spl_ask_put + do_spl_spawn_enqueue calls; DRY_RUN=0 runs them
#   4. DRAFT: a clear order with no placement prints the same calls with
#      the gaps marked, and runs nothing
#   5. a panel ask (the body names a spec or plan, or panel: true) is a Go
#      poll; panel: false lets the same body through as an ORDER
#   6. the item's options become the poll's options; OWNER_ASK_SWEEP_OUT
#      gets <msg8>.poll.md
#   7. DRY_RUN=1 (the default) runs nothing; DRY_RUN=0 runs exactly the
#      ORDER enqueues and the ASK needs-owner calls
#   8. a line that is not an object with a msg_id uuid is counted bad
#      (rc 1) and the other items still run; no file refuses
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
has() { [[ "$3" == *"$2"* ]] && pass "$1" || fail "$1" "no '$2' in: $3"; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat >"$T/enqueue" <<EOF
#!/usr/bin/env bash
printf 'enqueue %s %s %s %s\n' "\$1" "\$2" "\$3" "\$4" >>"$T/calls.txt"
EOF
cat >"$T/needs" <<EOF
#!/usr/bin/env bash
printf 'needs-owner %s %s\n' "\$1" "\$2" >>"$T/calls.txt"
EOF
chmod +x "$T/enqueue" "$T/needs"
TP=7c0de153-0000-4000-8000-000000001931
m() { printf '0000%04d-0000-4000-8000-000000000001' "$1"; }
{
  jq -nc --arg id "$(m 1)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"Should the tag be red or blue? Do it today.", issue:"SPL-5", issue_status:"wip", place:"claude:c002-tag-colour", class:"feature"}'
  jq -nc --arg id "$(m 2)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:false, body:"Rename it."}'
  jq -nc --arg id "$(m 3)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"Rename it.", ask_state:"queued"}'
  jq -nc --arg id "$(m 4)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"Rename it.", issue:"SPL-6", issue_status:"done"}'
  jq -nc --arg id "$(m 5)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"Rename it?", issue:"SPL-7", issue_status:"blocked", issue_labels:["needs-owner"]}'
  jq -nc --arg id "$(m 6)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"Rename the tab to Tags.", issue:"SPL-8", issue_status:"eval", place:"claude:c002-tab-tags", class:"feature"}'
  jq -nc --arg id "$(m 7)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"Rename the tab to Tags."}'
  jq -nc --arg id "$(m 8)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"Write the spec for the tag picker.", issue:"SPL-9", issue_status:"eval"}'
  jq -nc --arg id "$(m 9)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"Fix the spec link in the footer.", panel:false, place:"claude:c002-footer-link", class:"bug"}'
  jq -nc --arg id "$(m 10)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"x", question:"Which colour?", options:["Red","Blue"], issue:"SPL-10"}'
  echo 'not json'
  jq -nc --arg id "$(m 12)" --arg t "$TP" '{msg_id:$id, topic:$t, answered:true, body:"Is it done?", issue_status:"diss", issue:"SPL-12"}'
} >"$T/items.jsonl"

run_sweep() {  # extra env...
  (cd "$PROJ_ROOT" && env OWNER_ASK_ENQUEUE_CMD="$T/enqueue" OWNER_ASK_NEEDS_OWNER_CMD="$T/needs" ASK_BY=c-001@box \
    RUN_STDOUT_IS_DATA=1 "$@" ./run -a do_spl_owner_ask_sweep_enqueue 2>&1)
}
v() { grep -P "^[A-Z]+\t${1:0:8}\t" <<<"$2" | cut -f1,3; }

out="$(run_sweep OWNER_ASK_SWEEP_FILE="$T/items.jsonl" OWNER_ASK_SWEEP_OUT="$T/polls")"; rc=$?
# 1. RED CONTROL
[[ "$(v "$(m 1)" "$out")" == $'ASK\tShould the tag be red or blue?' ]] && pass "1. RED CONTROL: a question with a placement is an ASK, not an ORDER" || fail "1. item 1" "$out"
has "1. its poll form" $'  | ```poll\n  | Should the tag be red or blue?\n  | (Y) Yes\n  | (N) No\n  | ```' "$out"
has "1. its needs-owner call" "ISSUE_REF=SPL-5 OWNER_STEP='answer the poll in /t/$TP' DRY_RUN=0 ./run -a do_spl_issue_needs_owner" "$out"
# 2. SKIP
has "2. not answered" $'SKIP\tnot answered yet' "$(v "$(m 2)" "$out")"
for i in 3 4 5 12; do [[ "$(v "$(m $i)" "$out" | cut -f1)" == SKIP ]] || fail "2. item $i not SKIP" "$out"; done
has "2. queued" 'its ask is already queued in the spawn queue' "$out"
has "2. done" 'its issue SPL-6 is done' "$out"
has "2. needs-owner" 'its issue SPL-7 already carries needs-owner' "$out"
has "2. diss" 'its issue SPL-12 is diss' "$out"
# 3. ORDER
[[ "$(v "$(m 6)" "$out" | cut -f1)" == ORDER ]] && pass "3. a clear order with a placement is an ORDER" || fail "3. item 6" "$out"
has "3. its ask put" "ASK_ID=$(m 6) ASK_KIND=task ASK_FROM=c-001@box ASK_TOPIC=$TP ASK_DISCUSSION=$TP ./run -a do_spl_ask_put" "$out"
has "3. its enqueue" "ASK_ID=00000006 SPAWN_CLASS=feature SPAWN_PLACE=claude:c002-tab-tags ./run -a do_spl_spawn_enqueue" "$out"
# 4. DRAFT
[[ "$(v "$(m 7)" "$out" | cut -f1)" == DRAFT ]] && has "4. a DRAFT marks its gaps" "SPAWN_CLASS=<class> SPAWN_PLACE=<vendor:slug>" "$out" || fail "4. item 7" "$out"
# 5. panel
[[ "$(v "$(m 8)" "$out")" == $'ASK\tThis needs a panel first (spec or plan): open one?' ]] && pass "5. a spec ask needs a panel: ASK" || fail "5. item 8" "$out"
has "5. the panel poll is a Go" $'  | (GO) Go' "$out"
[[ "$(v "$(m 9)" "$out" | cut -f1)" == ORDER ]] && pass "5. panel:false lets 'spec' through as an ORDER" || fail "5. item 9" "$out"
# 6. options + out dir
has "6. the item's options" $'  | ```poll\n  | Which colour?\n  | (1) Red\n  | (2) Blue\n  | ```' "$out"
[[ "$(ls "$T/polls" | paste -sd' ')" == "00000001.poll.md 00000008.poll.md 00000010.poll.md" ]] && grep -qx '(2) Blue' "$T/polls/00000010.poll.md" && pass "6. OWNER_ASK_SWEEP_OUT holds one poll file per ASK" || fail "6. polls dir" "$(ls -la "$T/polls" 2>&1)"
# 7 + 8
[[ ! -e "$T/calls.txt" ]] && pass "7. DRY_RUN=1 ran nothing" || fail "7. dry run ran" "$(cat "$T/calls.txt")"
[[ $rc == 1 ]] && has "8. the bad line is counted and the rest ran" $'TOTAL\titems=12\tskip=5\task=3\torder=2\tdraft=1\tbad=1\tdry_run=1' "$out" || fail "8. rc $rc" "$out"
grep -v 'not json' "$T/items.jsonl" >"$T/good.jsonl"
out="$(run_sweep OWNER_ASK_SWEEP_FILE="$T/good.jsonl" DRY_RUN=0)"; rc=$?
want="needs-owner SPL-5 answer the poll in /t/$TP
enqueue $(m 6) $TP feature claude:c002-tab-tags
needs-owner SPL-9 answer the poll in /t/$TP
enqueue $(m 9) $TP bug claude:c002-footer-link
needs-owner SPL-10 answer the poll in /t/$TP"
[[ $rc == 0 && "$(cat "$T/calls.txt" 2>/dev/null)" == "$want" ]] && pass "7. DRY_RUN=0 ran exactly the 2 enqueues and the 3 needs-owner calls" || fail "7. DRY_RUN=0 rc $rc" "$(cat "$T/calls.txt" 2>/dev/null) | $out"
out="$(run_sweep)"; rc=$?
[[ $rc != 0 ]] && has "8. no OWNER_ASK_SWEEP_FILE refuses" "OWNER_ASK_SWEEP_FILE" "$out" || fail "8. no file rc $rc" "$out"

echo
[ "$fails" -eq 0 ] && { echo "ALL PASS"; exit 0; } || { echo "$fails FAILED"; exit 1; }
