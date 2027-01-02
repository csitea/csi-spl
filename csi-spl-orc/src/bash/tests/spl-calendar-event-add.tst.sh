#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: c-840 do_spl_calendar_event_add, with the hub operator call stubbed
# (the hub side, tenant isolation on Postgres included, is
# internal/hub/calendar_operator_test.go):
#   1. DRY_RUN (the default) prints the exact body and calls nothing: 0 writes
#   2. a missing or bad required var fails fast, before any call
#   3. DRY_RUN=0 POSTs the body as the SA, then reads the event back by id
#   4. tenant A cannot write into tenant B: the body names only TENANT_ID,
#      and the hub's refusals (403 tenant_mismatch, 400 topic of another
#      workspace) fail the action with no read-back
#   5. SPL-2282: the written entry's clickable link, on a workspace host and
#      on the apex for t1, its day from the event's start
#   6. SPL-5498: AUDIENCE and MENTIONS go into the body; private needs
#      MENTIONS with ORDERED_BY among them (else fail fast); a private event
#      is read back as its creator (?as=AGENT_ID), and so is every other
#      event (SPL-5963: with no AUDIENCE the hub may make it private)
#   7. SPL-5718: REMINDERS (15m,1h,1d) become the hub's typed reminders
#      ({amount, unit, method popup}); unset or empty omits the field; a bad
#      value fails fast with FATAL and no call; the read-back prints them
#   9. the cost, counted in processes (SPL-10288, run-loader.inc.sh): only the
#      run files in rl_init are sourced, none needed is missing
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
# shellcheck source=run-loader.inc.sh
source "$TEST_DIR/run-loader.inc.sh"
fails=0
rl_init "spl-calendar-event-add spl-hub-member-access-until"

run() {
  : >"$T/calls"
  env PROJ_PATH="$PROJ_ROOT" CALLS="$T/calls" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { :; }
    source "$RL_LOAD"
    do_spl_cloud_cnf() { SPL_CNF=/dev/null SPL_PROJECT=csi-spl-$ENV SPL_FQDN=spool.invalid; }
    spl_hub_operator_url() { SPL_HUB_URL=https://hub.invalid; }
    do_gcp_pin_account() { echo "pin" >>"$CALLS"; GCP_ACCOUNT=sa@example.iam.gserviceaccount.com; }
    do_gcp_require_live_account() { :; }
    spl_hub_operator_call() {
      echo "hub $1 $2 ${3:-}" >>"$CALLS"
      if [[ "$1" == POST ]]; then SPL_HUB_OP_STATUS="${STUB_CODE:-201}"; SPL_HUB_OP_BODY="${STUB_BODY:-}"
      else SPL_HUB_OP_STATUS=200; SPL_HUB_OP_BODY="${STUB_BODY:-}"; fi
    }
    do_spl_calendar_event_add' >"$T/o" 2>&1
}
TITLE_BG='Плащане: ДДС 2026-08, EUR 4 108,82'
SET=(ENV=dev TENANT_ID=wa TITLE="$TITLE_BG" DAY=2026-10-12 AGENT_ID=c-840 ORDERED_BY=HUM-10 DESCRIPTION="source msg 59c8455d")
WANT='{"tenant":"wa","agent_id":"c-840","title":"'"$TITLE_BG"'","description":"source msg 59c8455d","starts_at":"2026-10-12T00:00:00Z","ends_at":"2026-10-13T00:00:00Z","all_day":true,"ordered_by":"HUM-10"}'
EV='{"event":{"id":"0a1b2c3d","title":"'"$TITLE_BG"'","starts_at":"2026-10-12T00:00:00Z","ends_at":"2026-10-13T00:00:00Z","all_day":true,"creator_type":"agent","creator_id":"c-840","topic_id":"","audience":"workspace"}}'

# --- 1. dry run ---------------------------------------------------------------
run "${SET[@]}"; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && grep -qxF "$WANT" "$T/o" && grep -q "OK DRY_RUN would POST /v1/operator/calendar/events to https://hub.invalid in dev" "$T/o" \
  && pass "1. DRY_RUN (default) prints the exact body, 0 calls, 0 writes" || fail "1. dry: rc=$rc $(cat "$T/calls" "$T/o")"
run "${SET[@]}" DRY_RUN=1 ALL_DAY=0 DAY= STARTS_AT=2026-10-12T09:00:00Z ENDS_AT=2026-10-12T10:00:00Z TOPIC_ID=2eba6c6f-5a1b-4570-80df-7f7f478d36ad; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && grep -q '"starts_at":"2026-10-12T09:00:00Z","ends_at":"2026-10-12T10:00:00Z","all_day":false,"ordered_by":"HUM-10","topic_id":"2eba6c6f-5a1b-4570-80df-7f7f478d36ad"}' "$T/o" \
  && pass "1. a timed DRY_RUN with a topic, 0 calls" || fail "1. timed: rc=$rc $(cat "$T/calls" "$T/o")"

# --- 2. fail fast -------------------------------------------------------------
for bad in "ENV=" "ENV=stg" "TENANT_ID=" "TENANT_ID=W_1" "TITLE=" "DAY=" "DAY=2026-02-30" "DAY=12.10.2026" "AGENT_ID=" "AGENT_ID=HUM-10" \
           "ORDERED_BY=bob" "TOPIC_ID=a/b" "ALL_DAY=2" "DRY_RUN=yes"; do
  run "${SET[@]}" DRY_RUN=0 "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q FATAL "$T/o" && pass "2. $bad fails fast, no call" || fail "2. $bad: rc=$rc $(cat "$T/calls" "$T/o")"
done
for bad in "STARTS_AT=" "ENDS_AT=2026-10-12T08:00:00Z" "STARTS_AT=2026-10-12T09:00:00+02:00"; do
  run "${SET[@]}" DRY_RUN=0 ALL_DAY=0 DAY= STARTS_AT=2026-10-12T09:00:00Z ENDS_AT=2026-10-12T10:00:00Z "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && pass "2. ALL_DAY=0 $bad fails fast" || fail "2. timed $bad: rc=$rc $(cat "$T/calls" "$T/o")"
done
for bad in "ISSUE_KEYS=SPL-0" "ISSUE_KEYS=," "ISSUE_KEYS=nope" "ISSUE_KEYS=FOO-BAR-1" "EVENT_OWNER=bob" "EVENT_OWNER=c-1" "EVENT_OWNER=HUM-"; do
  run "${SET[@]}" DRY_RUN=0 "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q FATAL "$T/o" && pass "2. $bad fails fast, no call" || fail "2. $bad: rc=$rc $(cat "$T/calls" "$T/o")"
done
many=$(seq -s, -f 'SPL-%.0f' 1 21)
run "${SET[@]}" DRY_RUN=0 "ISSUE_KEYS=$many"; rc=$?
[[ $rc -ne 0 && ! -s "$T/calls" ]] && pass "2. 21 issue keys fail fast" || fail "2. many: rc=$rc $(cat "$T/o")"
run "${SET[@]}" ISSUE_KEYS='spl-12,SPL-12,12' EVENT_OWNER='c-840@box1'; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && grep -q '"issue_keys":\["spl-12","12"\]' "$T/o" && grep -q '"owner_id":"c-840@box1"' "$T/o" \
  && pass "1. ISSUE_KEYS deduped, EVENT_OWNER kept, 0 calls" || fail "1. links: rc=$rc $(cat "$T/o")"
run "${SET[@]}" ISSUE_KEYS=; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && grep -q '"issue_keys":\[\]' "$T/o" && ! grep -q owner_id "$T/o" \
  && pass "1. empty ISSUE_KEYS sends [], owner omitted" || fail "1. empty keys: rc=$rc $(cat "$T/o")"

# --- 3. the write and its read-back --------------------------------------------
run "${SET[@]}" DRY_RUN=0 STUB_BODY="$EV"; rc=$?
[[ $rc -eq 0 ]] && [[ "$(sed -n 1p "$T/calls")" == pin ]] && grep -qxF "hub POST /v1/operator/calendar/events $WANT" "$T/calls" \
  && grep -qxF "hub GET /v1/operator/calendar/events/0a1b2c3d?tenant=wa&as=c-840 " "$T/calls" \
  && grep -q '"creator_type":"agent","creator_id":"c-840"' "$T/o" && grep -q "OK event 0a1b2c3d in wa (dev), read back through the hub, creator agent c-840" "$T/o" \
  && pass "3. DRY_RUN=0 POSTs as the SA, reads the event back, creator the agent" || fail "3. write: rc=$rc $(cat "$T/calls" "$T/o")"

# --- 4. tenant A cannot write into tenant B -----------------------------------------
run "${SET[@]}" DRY_RUN=1 TENANT_ID=wb; rc=$?
[[ $rc -eq 0 ]] && grep -q '^{"tenant":"wb",' "$T/o" && ! grep -q '"wa"' "$T/o" \
  && pass "4. the body names TENANT_ID and no other workspace" || fail "4. body tenant: $(cat "$T/o")"
run "${SET[@]}" DRY_RUN=0 STUB_CODE=403 STUB_BODY='{"error":"tenant_mismatch","detail":"the credential belongs to another tenant"}'; rc=$?
[[ $rc -ne 0 ]] && ! grep -q '^hub GET' "$T/calls" && grep -q "FATAL the hub refused the operator call (403): the credential belongs to another tenant" "$T/o" \
  && pass "4. a hub 403 tenant_mismatch fails, nothing read back" || fail "4. 403: rc=$rc $(cat "$T/calls" "$T/o")"
run "${SET[@]}" DRY_RUN=0 TOPIC_ID=topic-of-b STUB_CODE=400 STUB_BODY='{"error":"bad_event","detail":"topic_id is not a topic of this workspace"}'; rc=$?
[[ $rc -ne 0 ]] && ! grep -q '^hub GET' "$T/calls" && grep -q "FATAL the event was not written (http 400): topic_id is not a topic of this workspace" "$T/o" \
  && pass "4. a topic of another workspace is refused, nothing read back" || fail "4. topic: rc=$rc $(cat "$T/calls" "$T/o")"
run "${SET[@]}" DRY_RUN=0 STUB_CODE=404 STUB_BODY='{"error":"not_found"}'; rc=$?
[[ $rc -ne 0 ]] && grep -q "deploy a hub with it" "$T/o" && pass "4. an old hub (404) fails" || fail "4. 404: rc=$rc $(cat "$T/o")"

# --- 5. the entry's clickable link (SPL-2282) ---------------------------------
L='https://wa.spool.invalid/calendar?d=2026-10-12&event=0a1b2c3d'
run "${SET[@]}" DRY_RUN=0 STUB_BODY="$EV"; rc=$?
[[ $rc -eq 0 ]] && grep -qxF "link=$L" "$T/o" && grep -qF '"audience":"workspace","reminders":null,"link":"'"$L"'"}' "$T/o" \
  && pass "5. a workspace's entry prints link=$L, also in its JSON line" || fail "5. ws link: rc=$rc $(cat "$T/o")"
EV_T1="${EV/2026-10-12T00:00:00Z/2026-10-14T09:30:00Z}"
run "${SET[@]}" DRY_RUN=0 TENANT_ID=t1 STUB_BODY="$EV_T1"; rc=$?
[[ $rc -eq 0 ]] && grep -qxF 'link=https://spool.invalid/calendar?d=2026-10-14&event=0a1b2c3d' "$T/o" \
  && pass "5. a t1 entry links on the apex, day from its start" || fail "5. t1 link: rc=$rc $(cat "$T/o")"
run "${SET[@]}" DRY_RUN=1; rc=$?
[[ $rc -eq 0 ]] && ! grep -q 'link=' "$T/o" && pass "5. DRY_RUN writes nothing, prints no link" || fail "5. dry link: $(cat "$T/o")"

# --- 6. AUDIENCE and MENTIONS (SPL-5498) ---------------------------------------
PRIV=(AUDIENCE=private MENTIONS='HUM-10, HUM-42,HUM-10')
run "${SET[@]}" "${PRIV[@]}"; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && grep -qF '"ordered_by":"HUM-10","audience":"private","mentions":["HUM-10","HUM-42"]}' "$T/o" \
  && pass "6. a private DRY_RUN sends audience and the deduped mentions, 0 calls" || fail "6. private dry: rc=$rc $(cat "$T/o")"
run "${SET[@]}" AUDIENCE=internal; rc=$?
[[ $rc -eq 0 ]] && grep -qF '"audience":"internal"}' "$T/o" && ! grep -q mentions "$T/o" \
  && pass "6. AUDIENCE=internal, no MENTIONS: no mentions field" || fail "6. internal: rc=$rc $(cat "$T/o")"
for bad in "AUDIENCE=public" "AUDIENCE=Private" "MENTIONS=bob" "MENTIONS=HUM-10,,HUM-42" "MENTIONS=c-840" \
           "MENTIONS=" "MENTIONS=HUM-42" "ORDERED_BY="; do
  run "${SET[@]}" "${PRIV[@]}" DRY_RUN=0 "$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && grep -q FATAL "$T/o" && pass "6. private $bad fails fast, no call" || fail "6. $bad: rc=$rc $(cat "$T/calls" "$T/o")"
done
EV_P="${EV/\"audience\":\"workspace\"/\"audience\":\"private\",\"mentions\":[\"HUM-10\",\"HUM-42\"]}"
run "${SET[@]}" "${PRIV[@]}" DRY_RUN=0 STUB_BODY="$EV_P"; rc=$?
[[ $rc -eq 0 ]] && grep -qxF "hub GET /v1/operator/calendar/events/0a1b2c3d?tenant=wa&as=c-840 " "$T/calls" \
  && grep -qF '"mentions":["HUM-10","HUM-42"],"audience":"private"' "$T/o" \
  && pass "6. a private event is read back as its creator agent, mentions printed" || fail "6. private read-back: rc=$rc $(cat "$T/calls" "$T/o")"

# --- 7. REMINDERS (SPL-5718) ---------------------------------------------------
R15='{"amount":15,"unit":"minutes","method":"popup"}'
run "${SET[@]}"; rc=$?
[[ $rc -eq 0 ]] && ! grep -q reminders "$T/o" && pass "7. REMINDERS unset: no reminders key" || fail "7. unset: rc=$rc $(cat "$T/o")"
run "${SET[@]}" REMINDERS=; rc=$?
[[ $rc -eq 0 ]] && ! grep -q reminders "$T/o" && pass "7. REMINDERS empty: no reminders key" || fail "7. empty: rc=$rc $(cat "$T/o")"
run "${SET[@]}" REMINDERS=15m; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && grep -qF '"reminders":['"$R15"']}' "$T/o" \
  && pass "7. REMINDERS=15m: one popup reminder of 15 minutes, 0 calls" || fail "7. 15m: rc=$rc $(cat "$T/o")"
run "${SET[@]}" REMINDERS='15m, 1h,15m,2d'; rc=$?
[[ $rc -eq 0 ]] && grep -qF '"reminders":['"$R15"',{"amount":1,"unit":"hours","method":"popup"},{"amount":2,"unit":"days","method":"popup"}]}' "$T/o" \
  && pass "7. REMINDERS=15m,1h,15m,2d: three, the repeat once" || fail "7. list: rc=$rc $(cat "$T/o")"
run "${SET[@]}" REMINDERS=28d; rc=$?
[[ $rc -eq 0 ]] && grep -qF '{"amount":28,"unit":"days","method":"popup"}' "$T/o" && pass "7. REMINDERS=28d (the 4-week cap) passes" || fail "7. 28d: rc=$rc $(cat "$T/o")"
for bad in abc 0m 15 m 15s 1.5h -5m 15m,,1h 29d 40321m 673h 1m,2m,3m,4m,5m,6m; do
  run "${SET[@]}" DRY_RUN=0 "REMINDERS=$bad"; rc=$?
  [[ $rc -ne 0 && ! -s "$T/calls" ]] && [[ "$(grep -c FATAL "$T/o")" -ge 1 ]] && pass "7. REMINDERS=$bad fails fast, no call" || fail "7. $bad: rc=$rc $(cat "$T/calls" "$T/o")"
done
EV_R="${EV/\"audience\":\"workspace\"/\"audience\":\"workspace\",\"reminders\":[$R15]}"
run "${SET[@]}" DRY_RUN=0 REMINDERS=15m STUB_BODY="$EV_R"; rc=$?
[[ $rc -eq 0 ]] && grep -qF "hub POST /v1/operator/calendar/events ${WANT%\}},\"reminders\":[$R15]}" "$T/calls" \
  && grep -qF '"reminders":['"$R15"'],"link":' "$T/o" \
  && pass "7. DRY_RUN=0 POSTs the reminders, the read-back line prints them" || fail "7. write: rc=$rc $(cat "$T/calls" "$T/o")"

# --- 8. _spl_calendar_require_actor (r98-01 one copy) --------------------------
out=$(bash -c 'do_log(){ echo "$*"; }; source "'"$PROJ_ROOT"'/src/bash/run/spl-calendar-event-add.func.sh"; _spl_calendar_require_actor c-840 HUM-10 && _spl_calendar_require_actor CLE-1 ""' 2>&1); rc=$?
[[ $rc -eq 0 && -z "$out" ]] && pass "8. _spl_calendar_require_actor accepts new/legacy agent and optional HUM-*" || fail "8. actor ok: rc=$rc $out"
out=$(bash -c 'do_log(){ echo "$*"; }; source "'"$PROJ_ROOT"'/src/bash/run/spl-calendar-event-add.func.sh"; _spl_calendar_require_actor HUM-10 ""' 2>&1); rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL AGENT_ID must be an agent id like c-042, got: 'HUM-10'"* ]] && pass "8. _spl_calendar_require_actor refuses bad AGENT_ID" || fail "8. bad agent: rc=$rc $out"
out=$(bash -c 'do_log(){ echo "$*"; }; source "'"$PROJ_ROOT"'/src/bash/run/spl-calendar-event-add.func.sh"; _spl_calendar_require_actor c-840 bob' 2>&1); rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL ORDERED_BY must be a HUM-* id, got: 'bob'"* ]] && pass "8. _spl_calendar_require_actor refuses bad ORDERED_BY" || fail "8. bad ordby: rc=$rc $out"
add_f="$PROJ_ROOT/src/bash/run/spl-calendar-event-add.func.sh"
[[ "$(grep -c "AGENT_ID must be an agent id" "$add_f")" -eq 1 && "$(grep -c "ORDERED_BY must be a HUM-\* id" "$add_f")" -eq 1 && "$(grep -c "_spl_calendar_require_actor " "$add_f")" -ge 1 ]] \
  && pass "8. one copy: spl-calendar-event-add.func.sh defines and calls _spl_calendar_require_actor once" || fail "8. add one copy"

rl_check "9. the cost (SPL-10288)"

(( fails == 0 )) && echo "ALL PASS: spl-calendar-event-add" || { echo "FAILED: $fails"; exit 1; }
