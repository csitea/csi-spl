#!/usr/bin/env bash
#------------------------------------------------------------------------------
# do_spl_channel_workspace_move (spec 169 T9, cases C11, C12, C17), against a
# STUBBED hub endpoint (CHANNEL_MOVE_HUB_CMD, the tests' seam; the stub keeps
# the journal of section 8.3 in a JSON file; section 12 goes through the real
# default seam, the T7 call, with only spl_hub_operator_call stubbed):
#   1. bad input is refused before any hub call
#   2. plan (the default) asks the hub for the plan only and changes nothing;
#      a seat with no <DST> desk makes it refuse, exit 3, naming it (C11);
#      the shared files print as PLAN lines and refuse nothing
#   3. run, DRY_RUN=1: reads the plan and the journal, prints the steps it
#      would run, makes no step call; DRY_RUN=0 without the owner's GO msg
#      id is refused, exit 3, before any hub call
#   4. run, DRY_RUN=0: P1 P2 P2b P3 P4 P5 P6 P7 in that order, the GO msg id
#      on every step; P2b probes each seat's <DST> desk; P5 rewrites the box
#      rule row and sends each lane one note old -> new key (C12)
#   5. C11: a failed P2b probe stops the move before P3/P4
#   6. C17: a crash in P5 -> the re-run resumes at P5 and finishes, no step
#      before it again, one note per lane in all; MOVE_FROM=P1 after P4
#      committed is refused, exit 3; a finished move re-run does nothing
#   7. copy: P1 P2 P3 P4 P7 only, no probe, no box step
#   8. MOVE_CMD=probe (P2b's send): the recipient must be an agent, never a
#      HUM-; DRY_RUN=1 checks only; DRY_RUN=0 sends agent -> agent through the
#      seat's <TO> desk on this machine, and a seat with no desk here fails;
#      on a box claimed by the <DST> workspace (spec 108) the desk cnf's guard
#      gets TENANT_ID=<DST> and the probe uses that workspace's desk
#   9. C24 (T9b, R4): plan prints the Cloud SQL backup retention and each log
#      bucket's retention, read as the pinned account (project and instance
#      from the real cnf, gcloud stubbed); a value it cannot read prints as
#      "not read: <reason>" and the plan keeps its exit code; run reads neither
#  10. C25, C26 (T9c, W2, F14): the box rule row's desk agent with no <DST> desk
#      on this box refuses plan and run, exit 3, naming it and the box; an
#      unreadable map or a malformed row refuses too. No row, no map, a row of
#      another env and a copy pass; plan says which box and file it read and
#      names the seats' other boxes; the rule file stays byte-equal
#  11. a hub refusal prints its reason (the FATAL is not captured with the
#      answer): plan, a refused step of run, an answer that is not JSON
#  12. the default seam (no CHANNEL_MOVE_HUB_CMD): POST /v1/operator/channel-moves
#      on the cnf's hub URL as the pinned account; the plan and its retention
#      lines (C24) through it; a whole move; a non-200 is a refusal with the
#      code and the answer; no per-env key = FATAL before any call
#  13. T8c (N5): P7 sends retention_days, in days, per kept copy that ends with a
#      retention: the bucket copies from the real cnf (lifecycle age + noncurrent
#      + soft delete), Cloud SQL's backup COUNT as days at one backup a day (the
#      later of it and the point-in-time logs); a value it cannot read is not
#      sent and prints "RETENTION <copy>: not read: <why>"; the report prints
#      each copy's date and .kept_until
#  14. the cost, counted in processes, never seconds (SPL-10288): every shell
#      sources only the run files the move needs, and none it needs is missing.
#      CONTROL: a shell that sources every run file is counted
# Every hub op, probe and send is recorded (CONTROL: an absent call means
# "not made", not "not recorded").
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "SKIP: no jq"; exit 0; }

MOVE=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
GO=12345678-9abc-4def-8123-456789abcdef
DOC=11111111-2222-4333-8444-555555555555

cat >"$T/plan.json" <<'EOF'
{"counts":{"messages":42,"issues":2},"shared":[],"mentions":[],"missing_desks":[],
 "members_lost":[],"kept":[{"store":"daily DB dumps","gone_by":"2026-11-29"}],"refuse":[],
 "shared_files":["f-shared-1"],
 "seats":[{"agent":"c-101","box":"box-desk"},{"agent":"c-102","box":"box-desk"}]}
EOF
printf '[{"agent":"c-201","topic":"dispatch-11112222","old_key":"SRC-7","new_key":"DST-1"}]\n' >"$T/lanes.json"
printf '{"settings":{"backupConfiguration":{"enabled":true,"startTime":"01:00","transactionLogRetentionDays":6,"backupRetentionSettings":{"retainedBackups":7,"retentionUnit":"COUNT"}}}}\n' >"$T/sql.json"
printf '[{"name":"projects/p/locations/global/buckets/_Default","retentionDays":30},{"name":"projects/p/locations/global/buckets/_Required","retentionDays":400}]\n' >"$T/log.json"

# The hub stub: request JSON on stdin, answer JSON on stdout; a journal file.
cat >"$T/hub" <<'EOF'
#!/usr/bin/env bash
req="$(cat)"; op="$(jq -r .op <<<"$req")"; step="$(jq -r '.step // ""' <<<"$req")"
[ "$op/$step" = step/P7 ] && jq -c .detail <<<"$req" >"$STUB_DIR/p7.detail"
echo "hub $op${step:+ $step} go=$(jq -r '.go_msg_id // ""' <<<"$req")" >>"$STUB_LOG"
J="$STUB_DIR/journal.json"
mark() { jq --arg s "$1" '.steps[$s] = "done"' "$J" >"$J.n" && mv "$J.n" "$J"; }
case "$op" in
  plan) cat "$STUB_DIR/plan.json" ;;
  journal) if [ -f "$J" ]; then cat "$J"; else echo '{"move_id":null,"steps":{}}'; fi ;;
  step)
    [ "${STUB_FAIL_STEP:-}" = "$step" ] && { echo '{"error":"injected"}'; exit 1; }
    if [ "$step" = P1 ]; then
      jq -n --arg m "$STUB_MOVE" --slurpfile p "$STUB_DIR/plan.json" '{move_id:$m, steps:{}, seats:$p[0].seats, lanes:[]}' >"$J"
    fi
    [ "$step" = P4 ] && jq --slurpfile l "$STUB_DIR/lanes.json" '.lanes = $l[0]' "$J" >"$J.n" && mv "$J.n" "$J"
    mark "$step"
    if [ "$step" = P7 ] && [ -n "${STUB_P7:-}" ]; then echo "$STUB_P7"
    elif [ "$step" = P7 ]; then echo '{"ok":true,"proofs":[{"name":"messages","count":0},{"name":"channels","count":0}],"report":["deliveries: 2 expired"],"kept":[{"store":"git history","gone_by":"never"}]}'
    elif [ "$step" = P4 ]; then jq -c '{ok:true, move_id, lost:[], new_keys:{}, report:["deliveries: 2 expired"]}' "$J"
    else jq -c '{ok:true, move_id}' "$J"; fi ;;
  mark) mark "$step"; jq -c '{ok:true, move_id}' "$J" ;;
  *) echo '{"error":"unknown op"}'; exit 1 ;;
esac
EOF
cat >"$T/probe" <<'EOF'
#!/usr/bin/env bash
echo "probe $CMB_TENANT $CMB_AGENT $CMB_TO $CMB_TASK" >>"$STUB_LOG"
[ "${CMB_PROBE_FAIL:-}" = "$CMB_AGENT" ] && exit 4
h="$(printf '%s' "$CMB_AGENT" | md5sum)"
printf '{"msg_id":"%s-%s-4%s-8%s-%s"}\n' "${h:0:8}" "${h:8:4}" "${h:12:3}" "${h:15:3}" "${h:18:12}"
EOF
cat >"$T/send" <<'EOF'
#!/usr/bin/env bash
printf 'send' >>"$STUB_LOG"; printf ' [%s]' "$@" >>"$STUB_LOG"; echo >>"$STUB_LOG"
[ -e "$STUB_DIR/send-fail" ] && { rm -f "$STUB_DIR/send-fail"; exit 1; }
exit 0
EOF
# gcloud: every call is recorded; never the real one, in any case of this file.
mkdir -p "$T/stub" "$T/home"
# c-101, the desk agent of reset_state's rule row, has its dst1 desk on this box
DESK="$T/home/.local/share/csi-spl/cloud/prd/desk/dst1/box-desk"
mkdir -p "$DESK/spool/c-101"
cat >"$T/stub/gcloud" <<'EOF'
#!/usr/bin/env bash
echo "gcloud $*" >>"$STUB_DIR/gcloud.log"
[ -n "${STUB_GCLOUD_HANG:-}" ] && exec sleep 30
case "$*" in
  "sql instances describe "*)
    [ -n "${STUB_SQL_DENY:-}" ] && { echo "WARNING: first line"; echo "ERROR: (gcloud.sql.instances.describe) HTTPError 403: not authorized"; } >&2 && exit 1
    echo "WARNING: a line on stderr must not break the JSON" >&2
    if [ -n "${STUB_SQL_JSON:-}" ]; then echo "$STUB_SQL_JSON"; else cat "$STUB_DIR/sql.json"; fi ;;
  "logging buckets list "*)
    [ -n "${STUB_LOG_DENY:-}" ] && { echo "ERROR: (gcloud.logging.buckets.list) PERMISSION_DENIED: logging.buckets.list" >&2; exit 1; }
    if [ -n "${STUB_LOG_JSON:-}" ]; then echo "$STUB_LOG_JSON"; else cat "$STUB_DIR/log.json"; fi ;;
  "logging read "*)
    [ -n "${STUB_READ_DENY:-}" ] && { echo "ERROR: (gcloud.logging.read) PERMISSION_DENIED: logging.views.access" >&2; exit 1; }
    if [ -n "${STUB_READ_EMPTY:-}" ]; then echo '[]'; else echo '[{"timestamp":"2026-11-07T00:00:00Z"}]'; fi ;;
  *) echo "ERROR: unexpected gcloud call" >&2; exit 9 ;;
esac
EOF
# dirname: a run file that forks it as it loads is counted in $T/dirname (14)
printf '#!/bin/sh\necho "$*" >>%q\nexec %q "$@"\n' "$T/dirname" "$(command -v dirname)" >"$T/stub/dirname"
chmod +x "$T/hub" "$T/probe" "$T/send" "$T/stub/gcloud" "$T/stub/dirname"

# The two run files the move's functions live in; all 883 of them cost 1 s in each
# of some 90 shells below (SPL-10288). CWM_RUN="" = every run file. A function that
# no sourced file has goes to $T/missing (14).
CWM_RUN="spl-channel-workspace-move spl-desk-up"

reset_state() {
  rm -rf "$T/journal.json" "$T/state" "$T/spool"; mkdir -p "$T/spool"
  printf 'src1\tproj\t%s\tprd\tc-101\n' "$DOC" >"$T/spool/channel-rules.tsv"
}

in_orc() {
  local snip="$1"; shift
  : >"$T/calls.log"; : >"$T/gcloud.log"
  env PATH="$T/stub:$PATH" HOME="$T/home" APP_PATH="$(dirname "$PROJ_ROOT")" SPL_PRIVATE_WARN=0 \
    GCP_ACCOUNT=pinned@example.com SPOOL_TEST=1 SPOOL_ROOT="$T/spool" CHANNEL_MOVE_STATE="$T/state" SPOOL_CHANNEL_RULES_MAP="$T/spool/channel-rules.tsv" \
    CHANNEL_MOVE_HUB_CMD="$T/hub" CMB_PROBE_CMD="$T/probe" CMB_SEND_CMD="$T/send" \
    STUB_LOG="$T/calls.log" STUB_DIR="$T" STUB_MOVE="$MOVE" PROJ_PATH="$PROJ_ROOT" ENV=prd SNIPPET="$snip" CWM_RUN="$CWM_RUN" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    command_not_found_handle() { [[ "$1" != @(_spl|spl|do|cr)_* ]] || echo "$1" >>"$STUB_DIR/missing"; echo "$1: command not found" >&2; return 127; }
    runs=("$PROJ_PATH"/src/bash/run/*.func.sh)
    [[ -z "$CWM_RUN" ]] || { read -ra runs <<<"$CWM_RUN"; runs=("${runs[@]/#/$PROJ_PATH/src/bash/run/}"); runs=("${runs[@]/%/.func.sh}"); }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "${runs[@]}"; do source "$f" || exit 97; done
    eval "$SNIPPET"' >"$T/out" 2>&1 </dev/null
}
ops() { grep -oE '^hub (step|mark) P[0-9b]+' "$T/calls.log" | awk '{print $3}' | paste -sd' ' -; }

G=(CHANNEL=src1/proj TO=dst1)
R=(MOVE_CMD=run DRY_RUN=0 MOVE_GO_MSG="$GO" MOVE_CALLER=c-007@boxb AGENT_ID=c-001)

# --- 1. input -------------------------------------------------------------------------
reset_state
for bad in 'CHANNEL=proj' 'CHANNEL=SRC/proj' "CHANNEL=src1/proj' or '1" 'TO=src1' 'TO=' 'MOVE_MODE=swap' \
  'MOVE_CMD=apply' 'DRY_RUN=yes' 'ENV=stg' 'TO_NAME=Bad Name' 'MOVE_FROM=P9'; do
  in_orc do_spl_channel_workspace_move "${G[@]}" "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls.log" ]] && pass "1. $bad refused before any call" || fail "1. $bad: rc=$rc $(cat "$T/out")"
done

# --- 2. plan --------------------------------------------------------------------------
in_orc do_spl_channel_workspace_move "${G[@]}"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/calls.log")" == "hub plan go=" && ! -e "$T/journal.json" ]] && grep -q 'messages 42' "$T/out" \
  && grep -q 'daily DB dumps' "$T/out" && pass "2. plan: one read-only plan call, counts and the kept list" || fail "2. plan: rc=$rc $(cat "$T/out" "$T/calls.log")"
[[ $rc -eq 0 ]] && grep -q '^PLAN shared file f-shared-1: a staying post lists it too, copied, not deleted in <SRC>$' "$T/out" \
  && pass "2. plan prints .shared_files as PLAN lines, no refusal" || fail "2. shared files: rc=$rc $(cat "$T/out")"
jq '.missing_desks = [{"agent":"c-102","box":"box-desk"}]' "$T/plan.json" >"$T/plan.miss"
cp "$T/plan.json" "$T/plan.ok"; cp "$T/plan.miss" "$T/plan.json"
in_orc do_spl_channel_workspace_move "${G[@]}"; rc=$?
[[ $rc -eq 3 ]] && grep -q 'c-102' "$T/out" && pass "2. C11 a seat with no dst1 desk: plan refuses, exit 3, names it" || fail "2. C11 plan: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}"; rc=$?
[[ $rc -eq 3 && -z "$(ops)" ]] && pass "2. C11 run with a missing desk: refused before P1, no step" || fail "2. C11 run: rc=$rc $(ops)"
cp "$T/plan.ok" "$T/plan.json"

# --- 3. dry run, GO -------------------------------------------------------------------
in_orc do_spl_channel_workspace_move "${G[@]}" MOVE_CMD=run; rc=$?
[[ $rc -eq 0 && -z "$(ops)" && ! -e "$T/journal.json" ]] && grep -q 'would run P1 P2 P2b P3 P4 P5 P6 P7' "$T/out" \
  && pass "3. run DRY_RUN=1: no step call, prints the steps" || fail "3. dry: rc=$rc $(cat "$T/out" "$T/calls.log")"
in_orc do_spl_channel_workspace_move "${G[@]}" MOVE_CMD=run DRY_RUN=0 MOVE_CALLER=c-007 AGENT_ID=c-001; rc=$?
[[ $rc -eq 3 && ! -s "$T/calls.log" ]] && grep -q 'MOVE_GO_MSG' "$T/out" && pass "3. DRY_RUN=0 without the owner's GO msg id: exit 3, no call" || fail "3. no GO: rc=$rc $(cat "$T/out")"

for who in HUM-10 '' 'c-007@Box B'; do
  in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" "MOVE_CALLER=$who"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q 'MOVE_CALLER must be the dst1 orchestrator seat' "$T/out" \
    && pass "3. MOVE_CALLER='$who' refused before any call (an agent seat only)" || fail "3. caller '$who': rc=$rc $(cat "$T/out")"
done

# --- 4. the whole move ----------------------------------------------------------------
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}"; rc=$?
[[ $rc -eq 0 && "$(ops)" == "P1 P2 P2b P3 P4 P5 P6 P7" ]] && pass "4. P1..P7 in order" || fail "4. order: rc=$rc '$(ops)' $(cat "$T/out")"
n_step="$(grep -c '^hub step' "$T/calls.log")"
[[ "$n_step" -eq 6 && "$n_step" -eq "$(grep -c "^hub step P[0-9b]* go=$GO\$" "$T/calls.log")" ]] \
  && pass "4. the GO msg id rides on every step" || fail "4. go: $(cat "$T/calls.log")"
grep -qx "probe dst1 c-101 c-007@boxb $MOVE" "$T/calls.log" && grep -qx "probe dst1 c-102 c-007@boxb $MOVE" "$T/calls.log" \
  && pass "4. P2b probes each seat's dst1 desk on the move's task" || fail "4. probes: $(cat "$T/calls.log")"
grep -q "^dst1	proj	$DOC	" "$T/spool/channel-rules.tsv" && pass "4. P5 rewrote the box rule row to dst1" || fail "4. rule row: $(cat "$T/spool/channel-rules.tsv")"
[[ "$(grep -c '^send' "$T/calls.log")" -eq 1 ]] && grep -q 'SRC-7 -> DST-1' "$T/calls.log" \
  && pass "4. C12 the lane gets one note old -> new" || fail "4. notes: $(cat "$T/calls.log")"
grep -q 'proof messages 0' "$T/out" && pass "4. P7 prints the proofs" || fail "4. proofs: $(cat "$T/out")"
grep -qx 'REPORT P4 deliveries: 2 expired' "$T/out" && grep -qx 'REPORT P7 deliveries: 2 expired' "$T/out" \
  && grep -qx 'KEPT git history until never' "$T/out" && [[ "$(grep -c '^KEPT' "$T/out")" -eq 1 ]] \
  && pass "4. P4's and P7's .report and P7's .kept are printed" || fail "4. report: $(cat "$T/out")"

# --- 5. C11 a failed probe ------------------------------------------------------------
reset_state
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" CMB_PROBE_FAIL=c-102; rc=$?
[[ $rc -ne 0 && "$(ops)" == "P1 P2" ]] && grep -q 'c-102' "$T/out" && grep -q "^src1	proj	" "$T/spool/channel-rules.tsv" \
  && pass "5. C11 a dead dst1 desk stops the move before P3/P4" || fail "5. C11: rc=$rc '$(ops)' $(cat "$T/out")"

# --- 6. C17 crash in P5, resume -------------------------------------------------------
reset_state; touch "$T/send-fail"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}"; rc=$?
[[ $rc -ne 0 && "$(ops)" == "P1 P2 P2b P3 P4" ]] && jq -e '.steps.P4 == "done" and .steps.P5 == null' "$T/journal.json" >/dev/null \
  && pass "6. C17 a crash in P5: P4 committed, P5 not marked" || fail "6. crash: rc=$rc '$(ops)' $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" MOVE_FROM=P1; rc=$?
[[ $rc -eq 3 && -z "$(ops)" ]] && grep -q 'P4' "$T/out" && pass "6. C17 MOVE_FROM=P1 after P4 committed: refused, exit 3" || fail "6. from P1: rc=$rc '$(ops)' $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" MOVE_CMD=run; rc=$?
[[ $rc -eq 0 ]] && grep -q 'would run P5 P6 P7' "$T/out" && pass "6. C17 a dry run shows the resume point P5" || fail "6. dry resume: $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}"; rc=$?
[[ $rc -eq 0 && "$(ops)" == "P5 P6 P7" ]] && ! grep -q '^probe' "$T/calls.log" \
  && pass "6. C17 the re-run resumes at P5 and finishes" || fail "6. resume: rc=$rc '$(ops)' $(cat "$T/out")"
[[ "$(grep -c '^send' "$T/calls.log")" -eq 1 ]] && grep -q "^dst1	proj	" "$T/spool/channel-rules.tsv" \
  && pass "6. C17 the resumed P5 sends the note once and the row is moved once" || fail "6. resume P5: $(cat "$T/calls.log")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}"; rc=$?
[[ $rc -eq 0 && -z "$(ops)" ]] && grep -q 'nothing to do' "$T/out" && pass "6. a finished move re-run does nothing" || fail "6. done: rc=$rc '$(ops)' $(cat "$T/out")"

# --- 7. copy --------------------------------------------------------------------------
reset_state
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" MOVE_MODE=copy MOVE_CALLER= AGENT_ID=; rc=$?
[[ $rc -eq 0 && "$(ops)" == "P1 P2 P3 P4 P7" ]] && ! grep -qE '^(probe|send)' "$T/calls.log" && grep -q "^src1	proj	" "$T/spool/channel-rules.tsv" \
  && pass "7. copy: P1 P2 P3 P4 P7, no probe, no box step" || fail "7. copy: rc=$rc '$(ops)' $(cat "$T/out")"

# --- 8. MOVE_CMD=probe ----------------------------------------------------------------
PR=(MOVE_CMD=probe TO=dst1 PROBE_AGENT=c-101 PROBE_TO=c-007@boxb PROBE_MOVE="$MOVE")
# the desk stubs: cnf, the host spool and the desk's spool send are recorded
DESK_STUBS='do_spl_desk_cnf() { echo desk-cnf >>"$STUB_LOG"; SPL_STATE_DIR="$STUB_DIR/deskstate"; SPL_HUB_URL=https://hub.invalid; }
spl_host_spool() { echo host-spool >>"$STUB_LOG"; }
spl_desk_spool() { printf "desk-spool" >>"$STUB_LOG"; printf " [%s]" "$@" >>"$STUB_LOG"; echo >>"$STUB_LOG"; echo "{\"msg_id\":\"$STUB_MOVE\"}"; }'
in_orc "$DESK_STUBS; do_spl_channel_workspace_move" "${PR[@]}" PROBE_TO=HUM-10 DRY_RUN=0; rc=$?
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q 'PROBE_TO must be the dst1 orchestrator seat' "$T/out" \
  && pass "8. a HUM- recipient: refused before the desk is read" || fail "8. hum: rc=$rc $(cat "$T/out" "$T/calls.log")"
in_orc "$DESK_STUBS; do_spl_channel_workspace_move" "${PR[@]}"; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q 'DRY_RUN would send the P2b probe c-101 -> c-007@boxb' "$T/out" \
  && pass "8. DRY_RUN=1: the argument check only, no desk call" || fail "8. dry: rc=$rc $(cat "$T/out")"
rm -rf "$T/deskstate"
in_orc "$DESK_STUBS; do_spl_channel_workspace_move" "${PR[@]}" DRY_RUN=0; rc=$?
[[ $rc -ne 0 ]] && grep -q 'no dst1 desk for c-101 on box-desk on this machine' "$T/out" && ! grep -q '^desk-spool' "$T/calls.log" \
  && pass "8. a seat with no dst1 desk on this machine: fails, nothing sent" || fail "8. no desk: rc=$rc $(cat "$T/out")"
mkdir -p "$T/deskstate/desk/dst1/box-desk/spool/c-101"
in_orc "$DESK_STUBS; do_spl_channel_workspace_move" "${PR[@]}" DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && grep -q "^desk-spool \[$T/deskstate/desk/dst1/box-desk\] \[box-desk\] \[dst1\] \[https://hub.invalid\] \[--\] \[send\] \[--from\] \[c-101\] \[--to\] \[c-007\] \[--to-box\] \[boxb\] \[--task\] \[$MOVE\] \[--kind\] \[note\] \[--body\] \[Channel move $MOVE: desk probe of c-101 in dst1" "$T/calls.log" \
  && grep -q "\"msg_id\":\"$MOVE\"" "$T/out" \
  && pass "8. DRY_RUN=0: agent -> agent through the seat's dst1 desk, the body names the move and the seat" || fail "8. send: rc=$rc $(cat "$T/out" "$T/calls.log")"

# a box claimed by dst1: the real guard (spl_box_ws_guard) in the cnf stub
mkdir -p "$T/ws/dst1/state/prd/desk/dst1/box-desk/spool/c-101"; echo dst1 >"$T/ws/claim"
CLAIM_STUBS='do_spl_desk_cnf() { echo "desk-cnf tenant=${TENANT_ID:-}" >>"$STUB_LOG"; spl_box_ws_guard "${TENANT_ID:-}" || return 1; SPL_HUB_URL=https://hub.invalid; }
spl_host_spool() { :; }
spl_desk_spool() { printf "desk-spool [%s]\n" "$1" >>"$STUB_LOG"; echo "{\"msg_id\":\"$STUB_MOVE\"}"; }'
in_orc "$CLAIM_STUBS; do_spl_channel_workspace_move" "${PR[@]}" DRY_RUN=0 SPL_WS_BASE="$T/ws"; rc=$?
[[ $rc -eq 0 ]] && grep -qx "desk-cnf tenant=dst1" "$T/calls.log" && grep -qx "desk-spool \[$T/ws/dst1/state/prd/desk/dst1/box-desk\]" "$T/calls.log" \
  && pass "8. a box claimed by dst1: the guard gets TENANT_ID=dst1, the probe uses the workspace's desk" || fail "8. claim: rc=$rc $(cat "$T/out" "$T/calls.log")"

# --- 9. C24 the plan prints the two retentions ----------------------------------------
reset_state
in_orc do_spl_channel_workspace_move "${G[@]}"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN retention Cloud SQL backups: 7 COUNT kept, point-in-time logs 6 days' "$T/out" \
  && pass "9. C24 plan prints the Cloud SQL backup retention" || fail "9. C24 sql: rc=$rc $(cat "$T/out" "$T/gcloud.log")"
grep -q 'PLAN retention log bucket _Default: 30 days' "$T/out" && grep -q 'PLAN retention log bucket _Required: 400 days' "$T/out" \
  && pass "9. C24 plan prints each log bucket's retention" || fail "9. C24 logs: $(cat "$T/out")"
[[ "$(wc -l <"$T/gcloud.log")" -eq 2 && "$(grep -c -- '--project=csi-spl-prd --account=pinned@example.com' "$T/gcloud.log")" -eq 2 ]] \
  && grep -q '^gcloud sql instances describe csi-spl-prd' "$T/gcloud.log" && grep -q '^gcloud logging buckets list ' "$T/gcloud.log" \
  && pass "9. C24 two reads only, project and instance from the cnf, the pinned account on each" || fail "9. C24 calls: $(cat "$T/gcloud.log")"
in_orc do_spl_channel_workspace_move "${G[@]}" STUB_SQL_DENY=1; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN retention Cloud SQL backups: not read: ERROR: (gcloud.sql.instances.describe) HTTPError 403' "$T/out" \
  && grep -q 'log bucket _Default: 30 days' "$T/out" && grep -q 'OK plan of' "$T/out" \
  && pass "9. C24 Cloud SQL unreadable: not read with the reason, the plan finishes" || fail "9. C24 sql deny: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" STUB_LOG_DENY=1; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN retention log buckets: not read: ERROR: (gcloud.logging.buckets.list) PERMISSION_DENIED' "$T/out" \
  && grep -q 'Cloud SQL backups: 7 COUNT' "$T/out" && grep -q 'OK plan of' "$T/out" \
  && pass "9. C24 log buckets unreadable: not read with the reason, the plan finishes" || fail "9. C24 log deny: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" GCP_ACCOUNT=; rc=$?
[[ $rc -eq 0 && ! -s "$T/gcloud.log" && "$(grep -c 'not read: .*no gcloud account' "$T/out")" -eq 2 ]] && grep -q 'OK plan of' "$T/out" \
  && pass "9. C24 no per-env key: both not read, no gcloud call, no owner fallback" || fail "9. C24 no key: rc=$rc $(cat "$T/out" "$T/gcloud.log")"
in_orc do_spl_channel_workspace_move "${G[@]}" 'STUB_SQL_JSON={"settings":{}}' 'STUB_LOG_JSON=[]'; rc=$?
[[ $rc -eq 0 ]] && grep -q 'Cloud SQL backups: not read: no backup retention in the answer' "$T/out" \
  && grep -q 'log buckets: not read: no bucket in the answer' "$T/out" \
  && pass "9. C24 an answer without the value: not read, nothing guessed" || fail "9. C24 empty: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" 'STUB_SQL_JSON={"settings":{"backupConfiguration":{"enabled":false}}}'; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN retention Cloud SQL backups: automated backups off' "$T/out" \
  && pass "9. C24 backups off is said, not read as a retention" || fail "9. C24 off: rc=$rc $(cat "$T/out")"
s=$SECONDS
in_orc do_spl_channel_workspace_move "${G[@]}" STUB_GCLOUD_HANG=1 CWM_GCLOUD_TIMEOUT=1; rc=$?
[[ $rc -eq 0 && $((SECONDS - s)) -lt 25 && "$(grep -c 'not read: gcloud gave no answer in 1 s' "$T/out")" -eq 2 ]] \
  && pass "9. C24 a hung gcloud: not read after the timeout, the plan finishes" || fail "9. C24 hang: rc=$rc $((SECONDS - s)) s $(cat "$T/out")"
cp "$T/plan.miss" "$T/plan.json"
in_orc do_spl_channel_workspace_move "${G[@]}"; rc=$?
[[ $rc -eq 3 ]] && grep -q 'Cloud SQL backups: 7 COUNT' "$T/out" && grep -q 'c-102' "$T/out" \
  && pass "9. C24 a refusing plan still prints them and exits 3" || fail "9. C24 refuse: rc=$rc $(cat "$T/out")"
cp "$T/plan.ok" "$T/plan.json"
in_orc do_spl_channel_workspace_move "${G[@]}" MOVE_CMD=run; rc=$?
[[ $rc -eq 0 && ! -s "$T/gcloud.log" ]] && pass "9. C24 run reads neither (plan only)" || fail "9. C24 run: rc=$rc $(cat "$T/gcloud.log")"

# --- 10. C25, C26 the box rule row ------------------------------------------------------
BX=boxa
Q=(SPOOL_DESK_BOX="$BX")
RULES="$T/spool/channel-rules.tsv"
reset_state; rm -rf "$DESK"; mkdir -p "${DESK%/*}/$BX/spool/c-101"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}"; rc=$?
[[ $rc -eq 0 ]] && grep -q "PLAN box rule: read $RULES on box $BX" "$T/out" && grep -q 'other boxes are not read' "$T/out" \
  && grep -q "PLAN box rule: src1/proj desk agent c-101 has its dst1 desk on box $BX" "$T/out" \
  && pass "10. C26 the desk is there: plan passes and says which box and file it read" || fail "10. C26 read: rc=$rc $(cat "$T/out")"
grep -q 'PLAN box rule: run this plan on box box-desk too' "$T/out" \
  && pass "10. C26 the hub's seats on another box are named" || fail "10. C26 other box: $(cat "$T/out")"
printf '# a comment\nsrc1\tother\t%s\tprd\tc-777\n' "$DOC" >>"$RULES"
before="$(sha256sum "$RULES")"; rm -rf "${DESK%/*}/$BX/spool/c-101"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}"; rc=$?
[[ $rc -eq 3 ]] && grep -q "REFUSE box rule: src1/proj desk agent c-101 has no dst1 desk on box $BX" "$T/out" && ! grep -q 'c-777' "$T/out" \
  && pass "10. C25 no dst1 desk: plan refuses, exit 3, names the agent and the box, only that channel's row" || fail "10. C25: rc=$rc $(cat "$T/out")"
[[ "$(sha256sum "$RULES")" == "$before" && -z "$(find "$T/spool" -maxdepth 1 -name 'channel-rules.tsv?*')" ]] \
  && pass "10. C26 read-only: the rule file is byte-equal, no lock or temp file beside it" || fail "10. C26 read-only: $(ls -a "$T/spool")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}" "${R[@]}"; rc=$?
[[ $rc -eq 3 && -z "$(ops)" ]] && grep -q 'REFUSE box rule' "$T/out" && pass "10. C25 run: refused before P1, no step" || fail "10. C25 run: rc=$rc '$(ops)' $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}" MOVE_CMD=run; rc=$?
[[ $rc -eq 3 ]] && grep -q 'REFUSE box rule' "$T/out" && ! grep -q 'PLAN box rule' "$T/out" && pass "10. C25 a dry run refuses too, without the plan's lines" || fail "10. C25 dry: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}" MOVE_MODE=copy; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN box rule: not checked, a copy moves no seat' "$T/out" && pass "10. C26 copy: the same row does not refuse" || fail "10. C26 copy: rc=$rc $(cat "$T/out")"
mkdir -p "${DESK%/*}/$BX/spool/c-101"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}"; rc=$?
[[ $rc -eq 0 ]] && pass "10. C25 seating the desk clears it" || fail "10. C25 seated: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}" DESK_BOX=boxb; rc=$?
[[ $rc -eq 3 ]] && grep -q 'has no dst1 desk on box boxa' "$T/out" && grep -q 'desk id boxb' "$T/out" && pass "10. C25 DESK_BOX picks the desk id looked at, and it is named" || fail "10. C25 DESK_BOX: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}" DESK_BOX=box-wui; rc=$?
[[ $rc -eq 3 ]] && grep -q 'REFUSE box rule: src1/proj' "$T/out" && grep -q 'box-wui' "$T/out" && pass "10. C25 a bad DESK_BOX: refused, cannot tell" || fail "10. C25 bad box: rc=$rc $(cat "$T/out")"
rm -rf "${DESK%/*}/$BX/spool/c-101"
printf 'src1\tproj\t%s\tdev\tc-101\n' "$DOC" >"$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN box rule: src1/proj row is for env dev, not prd: not checked' "$T/out" && pass "10. C26 a row of another env is said, not checked" || fail "10. C26 env: rc=$rc $(cat "$T/out")"
printf 'src1\tother\t%s\tprd\tc-101\n' "$DOC" >"$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN box rule: no row for src1/proj on box boxa' "$T/out" && pass "10. C26 no row: no refusal, said" || fail "10. C26 no row: rc=$rc $(cat "$T/out")"
rm -f "$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}"; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN box rule: no row for src1/proj on box boxa' "$T/out" && [[ ! -e "$RULES" ]] && pass "10. C26 no map: no refusal, none created" || fail "10. C26 no map: rc=$rc $(cat "$T/out")"
printf 'src1\tproj\tnot-a-uuid\tprd\tc-101\n' >"$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}"; rc=$?
[[ $rc -eq 3 ]] && grep -q 'REFUSE box rule: src1/proj cannot tell' "$T/out" && grep -q 'not-a-uuid' "$T/out" && pass "10. C25 a malformed row refuses" || fail "10. C25 malformed: rc=$rc $(cat "$T/out")"
if [[ "$(id -u)" != 0 ]]; then
  printf 'src1\tproj\t%s\tprd\tc-101\n' "$DOC" >"$RULES"; chmod 000 "$RULES"
  in_orc do_spl_channel_workspace_move "${G[@]}" "${Q[@]}"; rc=$?
  chmod 644 "$RULES"
  [[ $rc -eq 3 ]] && grep -q "REFUSE box rule: src1/proj cannot tell: $RULES exists but cannot be read" "$T/out" && pass "10. C25 an unreadable map refuses: unread is not no row" || fail "10. C25 unreadable: rc=$rc $(cat "$T/out")"
fi

# --- 11. a hub refusal prints its reason --------------------------------------------------
reset_state; rm -f "$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" CHANNEL_MOVE_HUB_CMD=/bin/false; rc=$?
[[ $rc -eq 1 ]] && grep -q 'FATAL the hub refused plan for src1/proj -> dst1 (exit 1)' "$T/out" \
  && pass "11. a hub that refuses plan: the FATAL is printed, exit 1" || fail "11. plan: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" 'CHANNEL_MOVE_HUB_CMD=echo "{\"error\":\"no_such_tenant\"}"; exit 1'; rc=$?
[[ $rc -eq 1 ]] && grep -q 'no_such_tenant' "$T/out" && pass "11. the hub's answer is in the FATAL" || fail "11. answer: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" 'CHANNEL_MOVE_HUB_CMD=echo not json'; rc=$?
[[ $rc -eq 1 ]] && grep -q 'the hub refused plan .*(exit 0): not json' "$T/out" && pass "11. an answer that is not JSON: said, with the answer" || fail "11. not json: rc=$rc $(cat "$T/out")"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" STUB_FAIL_STEP=P3; rc=$?
[[ $rc -ne 0 && "$(ops)" == "P1 P2 P2b P3" ]] && grep -q 'FATAL the hub refused step P3 .*injected' "$T/out" \
  && pass "11. a refused step of run: its FATAL and the hub's answer, no later step" || fail "11. step: rc=$rc '$(ops)' $(cat "$T/out")"

# --- 12. the default seam: the T7 endpoint ------------------------------------------------
# spl_hub_operator_call is the only stub: it records the call and hands the body
# to the hub stub; STUB_HTTP sets the code it answers with.
OPS='spl_hub_operator_call() { echo "op $1 $2 url=$SPL_HUB_URL as=$GCP_ACCOUNT" >>"$STUB_LOG"; echo "cap ${SPL_HUB_OP_MAX_TIME:-unset}" >>"$STUB_LOG"
  SPL_HUB_OP_BODY="$("$STUB_DIR/hub" <<<"$3")"; SPL_HUB_OP_STATUS="${STUB_HTTP:-200}"; }'
reset_state; rm -f "$RULES"
in_orc "$OPS; do_spl_channel_workspace_move" "${G[@]}" CHANNEL_MOVE_HUB_CMD=; rc=$?
[[ $rc -eq 0 && "$(grep -c '^op ' "$T/calls.log")" -eq 1 ]] && grep -qE '^op POST /v1/operator/channel-moves url=https://[a-z0-9.-]+ as=pinned@example.com$' "$T/calls.log" \
  && grep -q '^hub plan go=$' "$T/calls.log" && grep -q 'messages 42' "$T/out" \
  && pass "12. no CHANNEL_MOVE_HUB_CMD: plan is one POST to the T7 endpoint on the cnf's hub, as the pinned account" || fail "12. default plan: rc=$rc $(cat "$T/out" "$T/calls.log")"
grep -q 'PLAN retention Cloud SQL backups: 7 COUNT kept, point-in-time logs 6 days' "$T/out" && grep -q 'PLAN retention log bucket _Default: 30 days' "$T/out" \
  && [[ "$(grep -c -- '--account=pinned@example.com' "$T/gcloud.log")" -eq 2 ]] \
  && pass "12. C24 through the default seam: both retention lines, read as the pinned account" || fail "12. C24 default: $(cat "$T/out" "$T/gcloud.log")"
in_orc "$OPS; do_spl_channel_workspace_move" "${G[@]}" CHANNEL_MOVE_HUB_CMD= STUB_SQL_DENY=1; rc=$?
[[ $rc -eq 0 ]] && grep -q 'PLAN retention Cloud SQL backups: not read: ERROR: (gcloud.sql.instances.describe) HTTPError 403' "$T/out" && grep -q 'OK plan of' "$T/out" \
  && pass "12. C24 through the default seam: a value it cannot read prints not read, the plan finishes" || fail "12. C24 default deny: rc=$rc $(cat "$T/out")"
in_orc "$OPS; do_spl_channel_workspace_move" "${G[@]}" "${R[@]}" CHANNEL_MOVE_HUB_CMD=; rc=$?
[[ $rc -eq 0 && "$(ops)" == "P1 P2 P2b P3 P4 P5 P6 P7" && "$(grep -c '^op POST /v1/operator/channel-moves ' "$T/calls.log")" -eq "$(grep -c '^hub ' "$T/calls.log")" ]] \
  && grep -qx 'REPORT P4 deliveries: 2 expired' "$T/out" && pass "12. a whole move through the default seam, every hub op a POST" || fail "12. default run: rc=$rc '$(ops)' $(cat "$T/out")"
# SPL-5067: a step longer than curl's default 30 s must not hang up on the hub
# (a client that leaves rolls P4 back, every re-run); the cap is the cnf's Cloud
# Run request timeout, the hub's own limit.
CAP="$(yq -r '.env.hub.cloud_run.timeout_seconds' "$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")"
[[ "$CAP" =~ ^[1-9][0-9]*$ && "$(grep '^cap ' "$T/calls.log" | sort -u)" == "cap $CAP" ]] \
  && pass "12. SPL-5067 every hub op waits the cnf's Cloud Run request timeout ($CAP s)" || fail "12. cap: '$CAP' $(grep '^cap ' "$T/calls.log" | sort | uniq -c)"
in_orc "$OPS; yq() { case \"\$2\" in *timeout_seconds*) echo ;; *) command yq \"\$@\" ;; esac; }; do_spl_channel_workspace_move" "${G[@]}" CHANNEL_MOVE_HUB_CMD=; rc=$?
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q 'FATAL.*timeout_seconds' "$T/out" \
  && pass "12. SPL-5067 no request timeout in the cnf: FATAL, no hub call" || fail "12. no cap: rc=$rc $(cat "$T/out" "$T/calls.log")"
in_orc "$OPS; do_spl_channel_workspace_move" "${G[@]}" CHANNEL_MOVE_HUB_CMD= STUB_HTTP=409; rc=$?
[[ $rc -eq 1 ]] && grep -q 'answered HTTP 409' "$T/out" && grep -q 'FATAL the hub refused plan for src1/proj -> dst1 (exit 1): {"counts"' "$T/out" \
  && pass "12. a non-200 answer is a refusal: the code and the answer, exit 1" || fail "12. 409: rc=$rc $(cat "$T/out")"
in_orc "$OPS; do_spl_channel_workspace_move" "${G[@]}" CHANNEL_MOVE_HUB_CMD= GCP_ACCOUNT=; rc=$?
[[ $rc -ne 0 && ! -s "$T/calls.log" ]] && grep -q 'no gcloud account' "$T/out" \
  && pass "12. no per-env key: FATAL before any hub call, no owner fallback" || fail "12. no key: rc=$rc $(cat "$T/out" "$T/calls.log")"

# --- 13. T8c P7 sends retention_days and prints the dates -------------------------------
# The bucket days come from the real prd cnf: 045 30 + 7 soft delete, 046 90 + 30
# noncurrent + 30 soft delete, 052 30 + 7 noncurrent + 7, 056 30 + 7.
p7d() { jq -c '.retention_days' "$T/p7.detail" 2>/dev/null; }
reset_state; rm -f "$RULES" "$T/p7.detail"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}"; rc=$?
want='{"daily DB dumps":37,"off-project copy of the dumps":150,"Qto daily export":44,"box-state copy":37,"Cloud SQL automated backups":7,"hub logs":30}'
[[ $rc -eq 0 && "$(p7d | jq -S .)" == "$(jq -S . <<<"$want")" ]] && [[ "$(grep -c '^hub step P7' "$T/calls.log")" -eq 1 ]] \
  && pass "13. P7 sends retention_days in days for all six copies" || fail "13. detail: rc=$rc '$(p7d)' $(cat "$T/out")"
grep -qx 'RETENTION Cloud SQL automated backups: 7 days (7 backups kept, one a day at 01:00; point-in-time logs 6 days)' "$T/out" \
  && grep -qx 'RETENTION daily DB dumps: 37 days (045 backup_max_age_days + soft delete)' "$T/out" \
  && grep -qx 'RETENTION hub logs: 30 days (log bucket _Default, read back a line of csi-spl-hub-prd)' "$T/out" \
  && pass "13. each copy's days and how, the hub logs' from the cnf's bucket" || fail "13. lines: $(grep RETENTION "$T/out")"
grep -q -- '^gcloud logging read resource.type="cloud_run_revision" AND resource.labels.service_name="csi-spl-hub-prd" --project=csi-spl-prd --account=pinned@example.com --bucket=_Default --location=global ' "$T/gcloud.log" \
  && pass "13. the hub's line is read back from that bucket, as the pinned account" || fail "13. read: $(grep 'logging' "$T/gcloud.log")"
# RED CONTROLS: a bucket that holds no line of the hub, a denied read, and a cnf
# bucket the project does not have are each not sent, never a guessed date.
hub_logs_refused() { # <what> <why> <stub env...>
  local what="$1" why="$2"; shift 2
  reset_state; rm -f "$RULES" "$T/p7.detail"
  in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" "$@"; rc=$?
  [[ $rc -eq 0 && "$(p7d | jq 'has("hub logs")')" == false ]] && grep -qF "RETENTION hub logs: not read: $why" "$T/out" \
    && pass "13. hub logs, $what: not sent, said why" || fail "13. hub logs $what: rc=$rc '$(p7d)' $(grep RETENTION "$T/out")"
}
hub_logs_refused "no line of the hub in the bucket" "no line of csi-spl-hub-prd in log bucket _Default" STUB_READ_EMPTY=1
hub_logs_refused "the read denied" "ERROR: (gcloud.logging.read) PERMISSION_DENIED" STUB_READ_DENY=1
hub_logs_refused "the bucket list denied" "ERROR: (gcloud.logging.buckets.list) PERMISSION_DENIED" STUB_LOG_DENY=1
hub_logs_refused "the bucket not in the project" "no retention for log bucket _Default" 'STUB_LOG_JSON=[{"name":"projects/p/locations/global/buckets/other","retentionDays":30}]'
# 5.4: P7 prints the mentions it left, by class and by id, and they do not fail it
reset_state; rm -f "$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" 'STUB_P7={"ok":true,"proofs":[{"name":"scan messages.body (known 2 of 2, kept: 5.4)","count":0}],"mentions":{"uuid_with_redirect":1,"name_or_channel_id":1,"rows":[{"kind":"post","msg_id":"m-1","class":"uuid with redirect"},{"kind":"qto item","doc_id":"d-1","item_id":"i-1","class":"name or channel id"}]}}'; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'MENTIONS uuid with redirect 1, name or channel id 1' "$T/out" && grep -qx 'MENTION post m-1: uuid with redirect' "$T/out" \
  && grep -qx 'MENTION qto item d-1 i-1: name or channel id' "$T/out" && grep -qx 'proof scan messages.body (known 2 of 2, kept: 5.4) 0' "$T/out" \
  && pass "13. P7 prints the mentions left in place and holds" || fail "13. mentions: rc=$rc $(grep -E 'MENTION|proof' "$T/out")"
[[ "$(grep -c -- "^gcloud sql instances describe csi-spl-prd[-a-z]* --project=csi-spl-prd --account=pinned@example.com " "$T/gcloud.log")" -eq 1 ]] \
  && pass "13. Cloud SQL read once, as the pinned account" || fail "13. gcloud: $(cat "$T/gcloud.log")"
reset_state; rm -f "$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" STUB_SQL_DENY=1; rc=$?
[[ $rc -eq 0 && "$(p7d | jq 'has("Cloud SQL automated backups")')" == false && "$(p7d | jq '."daily DB dumps"')" == 37 ]] \
  && grep -q '^RETENTION Cloud SQL automated backups: not read: ERROR: (gcloud.sql.instances.describe) HTTPError 403' "$T/out" \
  && pass "13. Cloud SQL unreadable: not sent, said why, the others sent" || fail "13. sql deny: rc=$rc '$(p7d)' $(grep RETENTION "$T/out")"
for c in 'DAYS|7|01:00|6|unit DAYS' 'COUNT|7||6|no daily backup window' 'COUNT|7.5|01:00|6|no backup count' 'COUNT|0|01:00|6|no backup count'; do
  IFS='|' read -r u n st l why <<<"$c"
  j="{\"settings\":{\"backupConfiguration\":{\"enabled\":true,\"startTime\":\"$st\",\"transactionLogRetentionDays\":$l,\"backupRetentionSettings\":{\"retainedBackups\":$n,\"retentionUnit\":\"$u\"}}}}"
  reset_state; rm -f "$RULES"
  in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" "STUB_SQL_JSON=$j"; rc=$?
  [[ $rc -eq 0 && "$(p7d | jq 'has("Cloud SQL automated backups")')" == false ]] && grep -q "^RETENTION Cloud SQL automated backups: not read: .*$why" "$T/out" \
    && pass "13. Cloud SQL $u $n start '$st': not converted, not sent ($why)" || fail "13. sql $c: rc=$rc '$(p7d)' $(grep RETENTION "$T/out")"
done
reset_state; rm -f "$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" 'STUB_SQL_JSON={"settings":{"backupConfiguration":{"enabled":true,"startTime":"01:00","transactionLogRetentionDays":10,"backupRetentionSettings":{"retainedBackups":7,"retentionUnit":"COUNT"}}}}'; rc=$?
[[ $rc -eq 0 && "$(p7d | jq '."Cloud SQL automated backups"')" == 10 ]] \
  && pass "13. point-in-time logs kept longer than the backups: their days are sent" || fail "13. logs: rc=$rc '$(p7d)'"
reset_state; rm -f "$RULES" "$T/p7.detail"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" GCP_ACCOUNT=; rc=$?
[[ $rc -eq 0 && "$(p7d)" == '{}' && ! -s "$T/gcloud.log" && "$(grep -c '^RETENTION .*: not read: .*no gcloud account' "$T/out")" -eq 6 ]] \
  && pass "13. no per-env key: nothing sent, all six not read, no gcloud call" || fail "13. no key: rc=$rc '$(p7d)' $(cat "$T/out" "$T/gcloud.log")"
reset_state; rm -f "$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" MOVE_MODE=copy; rc=$?
[[ $rc -eq 0 && "$(p7d | jq '."box-state copy"')" == 37 ]] && pass "13. a copy's P7 sends them too" || fail "13. copy: rc=$rc '$(p7d)'"
P7A='{"ok":true,"proofs":[{"name":"messages","count":0}],"report":[],"kept_until":"not read: no date for hub logs",
 "kept":[{"store":"daily DB dumps","gone_by":"their retention: 2026-12-12","expires":"2026-12-12"},
 {"store":"hub logs","gone_by":"the log bucket'"'"'s retention: not read: no retention_days in P7'"'"'s detail","expires":"not read: no retention_days in P7'"'"'s detail"},
 {"store":"git history","gone_by":"never","expires":"never"}]}'
reset_state; rm -f "$RULES"
in_orc do_spl_channel_workspace_move "${G[@]}" "${R[@]}" "STUB_P7=$P7A"; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'KEPT daily DB dumps until 2026-12-12' "$T/out" && grep -qx "KEPT hub logs until not read: no retention_days in P7's detail" "$T/out" \
  && grep -qx 'KEPT git history until never' "$T/out" && grep -qx 'KEPT_UNTIL not read: no date for hub logs' "$T/out" \
  && pass "13. the report prints each copy's date and .kept_until" || fail "13. report: rc=$rc $(grep KEPT "$T/out")"

# --- 14. the cost (SPL-10288) -------------------------------------------------------------
# other_runs -> how many dirname starts came from a run file other than the move's two
other_runs() { grep -E '/src/bash/run/[^/]+\.func\.sh$' "$T/dirname" | grep -cvE "/(${CWM_RUN// /|})\.func\.sh\$"; }
[[ ! -s "$T/missing" ]] && pass "14. no run file is missing from CWM_RUN" || fail "14. add to CWM_RUN the run file of: $(sort -u "$T/missing" | xargs)"
n="$(other_runs)"
[[ "$n" -eq 0 ]] && pass "14. no shell sourced another run file" || fail "14. $n dirname starts from other run files, want 0: are all run files sourced again?"
in_orc : CWM_RUN=; rc=$?
n=$(( $(other_runs) - n ))
[[ $rc -eq 0 && $n -gt 0 ]] && pass "14. CONTROL: one shell with every run file: $n such starts" || fail "14. CONTROL: rc=$rc, every run file sourced and $n counted"

echo "spl-channel-workspace-move: $fails failure(s)"
[[ $fails -eq 0 ]]
