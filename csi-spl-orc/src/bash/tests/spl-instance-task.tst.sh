#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_instance_task (SPL-8546), the agent's door to the hub's
#          instance scheduled tasks (/v1/operator/tasks, spec 187 5.1). The
#          real spl_hub_operator_call runs against a stubbed gcloud (mints a
#          fake id token) and a stubbed curl that records each request and
#          answers the next canned reply of its method:
#   1. bad args (cmd, TASK_ID, tenant, max objects, missing create fields,
#      no TASK_TENANTS) fail before any cloud or hub call
#   2. DRY_RUN create prints the POST body (cron agent task, scope channel
#      #scheduled-runs, the prompt file, the tenants) and calls nothing
#   3. DRY_RUN update / delete print their request and call nothing
#   4. list calls GET even under DRY_RUN=1 (a read) and prints one row per task
#   5. DRY_RUN=0 create: GET (name not taken), POST, GET read-back; the token
#      rides a -K file, never argv
#   6. create refuses a name already live, and sends no POST
#   7. update PUTs the listed task with only the set fields changed (a zero
#      trigger_spec.at is dropped), then reads it back
#   8. delete: DELETE then a list without it; a list that still has it fails
#   9. a 4xx answer fails the run with the hub's detail
#  10. set-settings refuses a non-object or a non tasks.* key before any call;
#      DRY_RUN prints the PUT and calls nothing; settings reads under DRY_RUN=1
#  11. DRY_RUN=0 set-settings PUTs {"settings": ...} and reads each key back
#  12. a read-back that differs from what was sent fails the run
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN=spl-instance-task
orc_stub 1 docker cloud-sql-proxy spool tmux
printf '#!/bin/sh\necho "gcloud $*" >>"$STUB_LOG"\necho FAKE-ID-TOKEN\n' >"$T/stub/gcloud"; chmod +x "$T/stub/gcloud"
# curl: record "<METHOD> <url> <data>" and the argv, answer $T/q/<METHOD>.<n>
# (line 1 the code, the rest the body) into the -o file, print the code.
cat >"$T/stub/curl" <<'EOF'
#!/usr/bin/env bash
echo "curl-argv $*" >>"$STUB_LOG"
out="" m=GET data="" url=""
while (( $# )); do
  case "$1" in
    -o) out="$2"; shift ;; -X) m="$2"; shift ;; --data-binary) data="$(cat)"; shift ;;
    -m|-w|-K|-H) shift ;; -*) ;; *) url="$1" ;;
  esac; shift
done
echo "$m $url $data" >>"$Q/calls"
n=$(( $(cat "$Q/$m.n" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$Q/$m.n"
f="$Q/$m.$n"; [[ -f "$f" ]] || f="$Q/$m.last"
[[ -f "$f" ]] || exit 7
tail -n +2 "$f" >"$out"; head -n 1 "$f" | tr -d '\n'
EOF
chmod +x "$T/stub/curl"

SNIP='do_spl_cloud_cnf() { SPL_CNF="$CNF"; mkdir -p "$SPL_STATE_DIR"; }
do_gcp_pin_account() { GCP_ACCOUNT=sa@example.iam.gserviceaccount.com; }
do_gcp_require_live_account() { :; }
do_spl_instance_task'
printf 'env:\n  dns:\n    api_fqdn: hub.example.com\n' >"$T/cnf.yaml"
printf 'Triage the open issues.\nLine "two".\n' >"$T/prompt.md"
ID=4b6f1c2a-1111-4c3d-8e9f-000000000001
TASK='{"task_id":"'"$ID"'","level":"instance","name":"Issue triage","template":"","scope_object":"channel","scope_where":["scheduled-runs"],"scope_query":"name:scheduled-runs","max_objects":1,"trigger_kind":"cron","trigger_spec":{"at":"0001-01-01T00:00:00Z","cron":"0 */2 * * *"},"tz":"UTC","action_kind":"agent","action_spec":{"prompt":"old"},"state":"on","paused_reason":"","next_due_at":"2026-12-19T14:00:00Z","tenants":["t1"]}'
q() { printf '%s\n%s\n' "$2" "$3" >"$T/q/$1"; } # q <METHOD.n> <code> <body>
run() {
  rm -rf "$T/q"; mkdir -p "$T/q"; : >"$T/calls.log"; : >"$T/q/calls"
  [[ -n "${QSET:-}" ]] && eval "$QSET"
  in_orc SNIPPET="$SNIP" CNF="$T/cnf.yaml" Q="$T/q" "$@" >"$T/o" 2>&1
  rc=$?
}
calls() { cat "$T/q/calls"; }

# 1 ---------------------------------------------------------------------------
bad=0
for a in "INSTANCE_TASK_CMD=drop" "INSTANCE_TASK_CMD=delete" "INSTANCE_TASK_CMD=update TASK_ID=ABC" \
  "INSTANCE_TASK_CMD=list TASK_TENANTS=T_1" "TASK_MAX_OBJECTS=501" "TASK_MAX_OBJECTS=x" "TASK_STATE=off" "RUNS_LIMIT=0" \
  "INSTANCE_TASK_CMD=create TASK_CRON=x TASK_TENANTS=t1 TASK_PROMPT=p" \
  "INSTANCE_TASK_CMD=create TASK_NAME=n TASK_TENANTS=t1 TASK_PROMPT=p" \
  "INSTANCE_TASK_CMD=create TASK_NAME=n TASK_CRON=x TASK_PROMPT=p" \
  "INSTANCE_TASK_CMD=create TASK_NAME=n TASK_CRON=x TASK_TENANTS=t1" \
  "INSTANCE_TASK_CMD=create TASK_NAME=n TASK_CRON=x TASK_TENANTS=t1 TASK_PROMPT_FILE=$T/none" "ENV=stg"; do
  # shellcheck disable=SC2086 # each case is a list of VAR=value words
  run $a
  if [[ $rc -eq 0 || -s "$T/calls.log" ]] || ! grep -q FATAL "$T/o"; then bad=1; echo "  case '$a': rc=$rc $(cat "$T/o" "$T/calls.log")"; fi
done
run INSTANCE_TASK_CMD=create TASK_NAME=n TASK_CRON=x TASK_PROMPT=p
(( bad == 0 )) && grep -q 'EVERY workspace' "$T/o" && pass "1. bad args fail before any call (and create without TASK_TENANTS says why)" || fail "1. $(cat "$T/o")"

# 2 ---------------------------------------------------------------------------
run INSTANCE_TASK_CMD=create TASK_NAME="Issue triage" TASK_CRON="0 */2 * * *" TASK_TENANTS="t1, csitea" TASK_PROMPT_FILE="$T/prompt.md"
body="$(sed -n 's#^POST /v1/operator/tasks ##p' "$T/o")"
[[ $rc -eq 0 && ! -s "$T/calls.log" && -z "$(calls)" ]] && grep -q 'OK DRY_RUN would create' "$T/o" &&
  jq -e '.trigger_kind == "cron" and .trigger_spec == {cron: "0 */2 * * *"} and .action_kind == "agent"
    and .action_spec == {prompt: "Triage the open issues.\nLine \"two\"."} and .tenants == ["t1","csitea"]
    and .scope_object == "channel" and .scope_where == ["scheduled-runs"] and .scope_query == "name:scheduled-runs"
    and .max_objects == 1 and .tz == "UTC" and .state == "on"' <<<"$body" >/dev/null &&
  pass "2. DRY_RUN create prints the POST body and calls nothing" || fail "2. rc=$rc $(cat "$T/o" "$T/calls.log")"

# 3 ---------------------------------------------------------------------------
run INSTANCE_TASK_CMD=update TASK_ID=$ID TASK_STATE=paused; r1=$rc; o1="$(cat "$T/o")"; c1="$(cat "$T/calls.log")"
run INSTANCE_TASK_CMD=delete TASK_ID=$ID
[[ $r1 -eq 0 && $rc -eq 0 && -z "$c1" && ! -s "$T/calls.log" ]] && grep -q "PUT /v1/operator/tasks/$ID .*TASK_STATE=paused" <<<"$o1" &&
  grep -q "^DELETE /v1/operator/tasks/$ID$" "$T/o" &&
  pass "3. DRY_RUN update and delete print their request and call nothing" || fail "3. $o1 $(cat "$T/o") $c1"

# 4 ---------------------------------------------------------------------------
QSET="q GET.1 200 '{\"tasks\":[$TASK]}'" run
[[ $rc -eq 0 && "$(calls)" == "GET https://hub.example.com/v1/operator/tasks " ]] &&
  grep -q "^$ID state=on next=2026-12-19T14:00:00Z cron=0 \*/2 \* \* \* tz=UTC tenants=t1 name=Issue triage$" "$T/o" &&
  grep -q 'OK 1 instance task(s) in dev' "$T/o" &&
  pass "4. list reads under DRY_RUN=1 and prints one row per task" || fail "4. rc=$rc $(calls) $(cat "$T/o")"

# 5 ---------------------------------------------------------------------------
QSET="q GET.1 200 '{\"tasks\":[]}'; q POST.1 201 '$TASK'; q GET.2 200 '{\"tasks\":[$TASK]}'" \
  run DRY_RUN=0 INSTANCE_TASK_CMD=create TASK_NAME="Issue triage" TASK_CRON="0 */2 * * *" TASK_TENANTS=t1 TASK_PROMPT=x
[[ $rc -eq 0 && "$(calls | cut -d' ' -f1 | tr '\n' ' ')" == "GET POST GET " ]] && grep -q "OK created instance task $ID in dev, read back" "$T/o" &&
  grep -q 'gcloud auth print-identity-token --audiences=https://hub.example.com --account=sa@example.iam.gserviceaccount.com' "$T/calls.log" &&
  ! grep -q FAKE-ID-TOKEN "$T/calls.log" &&
  pass "5. DRY_RUN=0 create: GET, POST, read back; the token never on argv" || fail "5. rc=$rc $(calls) $(cat "$T/o" "$T/calls.log")"

# 6 ---------------------------------------------------------------------------
QSET="q GET.1 200 '{\"tasks\":[$TASK]}'" run DRY_RUN=0 INSTANCE_TASK_CMD=create TASK_NAME="Issue triage" TASK_CRON="0 * * * *" TASK_TENANTS=t1 TASK_PROMPT=x
[[ $rc -ne 0 ]] && ! grep -q '^POST' "$T/q/calls" && grep -q "already exists: $ID" "$T/o" &&
  pass "6. create refuses a live name and sends no POST" || fail "6. rc=$rc $(calls) $(cat "$T/o")"

# 7 ---------------------------------------------------------------------------
QSET="q GET.last 200 '{\"tasks\":[$TASK]}'; q PUT.1 200 '$TASK'" run DRY_RUN=0 INSTANCE_TASK_CMD=update TASK_ID=$ID TASK_CRON="0 * * * *" TASK_PROMPT=new
put="$(sed -n "s#^PUT https://hub.example.com/v1/operator/tasks/$ID ##p" "$T/q/calls")"
[[ $rc -eq 0 && "$(calls | cut -d' ' -f1 | tr '\n' ' ')" == "GET PUT GET " ]] &&
  jq -e '.trigger_spec == {cron: "0 * * * *"} and .action_spec.prompt == "new" and .name == "Issue triage"
    and .tenants == ["t1"] and .scope_where == ["scheduled-runs"] and (has("task_id") | not)' <<<"$put" >/dev/null &&
  pass "7. update PUTs the listed task with only the set fields changed" || fail "7. rc=$rc $(calls) $(cat "$T/o")"
QSET="q GET.last 200 '{\"tasks\":[$TASK]}'; q PUT.1 200 '$TASK'" run DRY_RUN=0 INSTANCE_TASK_CMD=update TASK_ID=$ID TASK_STATE=paused
put="$(sed -n "s#^PUT https://hub.example.com/v1/operator/tasks/$ID ##p" "$T/q/calls")"
[[ $rc -eq 0 ]] && jq -e '.state == "paused" and .trigger_spec == {cron: "0 */2 * * *"} and .action_spec.prompt == "old"' <<<"$put" >/dev/null &&
  pass "7b. a pause keeps the schedule and the prompt, and drops the zero at" || fail "7b. rc=$rc $put $(cat "$T/o")"

# 8 ---------------------------------------------------------------------------
QSET="q DELETE.1 204 ''; q GET.1 200 '{\"tasks\":[]}'" run DRY_RUN=0 INSTANCE_TASK_CMD=delete TASK_ID=$ID; r1=$rc
QSET="q DELETE.1 204 ''; q GET.1 200 '{\"tasks\":[$TASK]}'" run DRY_RUN=0 INSTANCE_TASK_CMD=delete TASK_ID=$ID
[[ $r1 -eq 0 && $rc -ne 0 ]] && grep -q 'the list still has it' "$T/o" &&
  pass "8. delete reads back; a list that still has the task fails" || fail "8. r1=$r1 rc=$rc $(cat "$T/o")"

# 9 ---------------------------------------------------------------------------
QSET="q GET.1 200 '{\"tasks\":[]}'; q POST.1 400 '{\"error\":\"bad_task\",\"detail\":\"cron: below the floor\"}'" \
  run DRY_RUN=0 INSTANCE_TASK_CMD=create TASK_NAME=n TASK_CRON="* * * * *" TASK_TENANTS=t1 TASK_PROMPT=x
[[ $rc -ne 0 ]] && grep -q 'FAIL create: http 400 cron: below the floor' "$T/o" &&
  pass "9. a 4xx fails the run with the hub's detail" || fail "9. rc=$rc $(cat "$T/o")"

# 10 --------------------------------------------------------------------------
bad=0
for v in '' '[1]' '{}' '{"runs":1}' 'x'; do
  run INSTANCE_TASK_CMD=set-settings TASK_SETTINGS="$v"
  if [[ $rc -eq 0 || -s "$T/calls.log" ]] || ! grep -q 'set-settings needs TASK_SETTINGS' "$T/o"; then bad=1; echo "  case '$v': rc=$rc $(cat "$T/o")"; fi
done
SET='{"tasks.instance.runs_per_day":100}'
run INSTANCE_TASK_CMD=set-settings TASK_SETTINGS="$SET"; r1=$rc; o1="$(cat "$T/o")"; c1="$(calls)"
QSET="q GET.1 200 '{\"settings\":{\"tasks.instance.runs_per_day\":50,\"tasks.enabled\":true}}'" run INSTANCE_TASK_CMD=settings
(( bad == 0 )) && [[ $r1 -eq 0 && -z "$c1" ]] && grep -q '^PUT /v1/operator/task-settings {"settings":{"tasks.instance.runs_per_day":100}}$' <<<"$o1" &&
  [[ $rc -eq 0 && "$(calls)" == "GET https://hub.example.com/v1/operator/task-settings " ]] && grep -q '^tasks.instance.runs_per_day=50$' "$T/o" &&
  pass "10. set-settings args refused before any call; its dry run calls nothing; settings reads" || fail "10. r1=$r1 rc=$rc $o1 $(cat "$T/o")"

# 11 --------------------------------------------------------------------------
QSET="q PUT.1 200 '{}'; q GET.1 200 '{\"settings\":{\"tasks.instance.runs_per_day\":100}}'" run DRY_RUN=0 INSTANCE_TASK_CMD=set-settings TASK_SETTINGS="$SET"
[[ $rc -eq 0 ]] && grep -q '^PUT https://hub.example.com/v1/operator/task-settings {"settings":{"tasks.instance.runs_per_day":100}}$' "$T/q/calls" &&
  grep -q '^tasks.instance.runs_per_day=100$' "$T/o" && grep -q 'OK set 1 instance task setting(s) in dev, read back' "$T/o" &&
  pass "11. DRY_RUN=0 set-settings PUTs the keys and reads them back" || fail "11. rc=$rc $(calls) $(cat "$T/o")"

# 12 --------------------------------------------------------------------------
QSET="q PUT.1 200 '{}'; q GET.1 200 '{\"settings\":{\"tasks.instance.runs_per_day\":50}}'" run DRY_RUN=0 INSTANCE_TASK_CMD=set-settings TASK_SETTINGS="$SET"
[[ $rc -ne 0 ]] && grep -q 'FAIL set-settings read back: tasks.instance.runs_per_day=50, sent 100' "$T/o" &&
  pass "12. a read-back that differs fails the run" || fail "12. rc=$rc $(cat "$T/o")"

echo "fails=$fails"
exit $(( fails > 0 ))
