#!/bin/bash
#------------------------------------------------------------------------------
# @description Read and write the hub's INSTANCE scheduled tasks AS AN AGENT,
# @description THROUGH THE HUB: /v1/operator/tasks (operator_tasks.go, spec 187
# @description 5.1, SPL-8546), the routes the env's service account may call
# @description (a member's /v1/tasks takes a signed-in session only). An
# @description instance task runs as HUB-0 in each workspace of TASK_TENANTS;
# @description its runs post in that workspace's #scheduled-runs, one topic per
# @description task. list, runs and settings only read and always call the
# @description hub; create, update, delete and set-settings print their request
# @description with DRY_RUN=1 (default) and send nothing, then send it with
# @description DRY_RUN=0 and read it back. settings / set-settings are the
# @description instance limits of spec 187 5.1 (/v1/operator/task-settings).
# @param ENV (required) - dev or prd
# @param INSTANCE_TASK_CMD (optional) - list (default), runs, create, update, delete, settings or set-settings
# @param TASK_ID (optional) - the task uuid; needed by update and delete, narrows runs
# @param TASK_NAME (optional) - the task's name, 1..120 characters; needed by create
# @param TASK_PROMPT (optional) - the agent prompt, 1..4000 characters; create needs it or TASK_PROMPT_FILE
# @param TASK_PROMPT_FILE (optional) - a file holding the agent prompt (wins over TASK_PROMPT)
# @param TASK_CRON (optional) - 5-field cron, e.g. "0 */2 * * *"; needed by create
# @param TASK_TZ (optional) - IANA zone of the cron; default UTC
# @param TASK_TENANTS (optional) - comma list of workspace slugs it runs in; needed by create (an empty list would mean every workspace)
# @param TASK_AGENT (optional) - the member id of the agent to ask; empty = the workspace's most recently seen online agent
# @param TASK_SCOPE_OBJECT (optional) - channel (default), topic, message or issue
# @param TASK_SCOPE_WHERE (optional) - comma list of channel ids; default scheduled-runs
# @param TASK_SCOPE_QUERY (optional) - search query of the scope; default name:scheduled-runs
# @param TASK_MAX_OBJECTS (optional) - objects quoted in the prompt, 1..500; default 1
# @param TASK_STATE (optional) - on or paused (update: pause or resume)
# @param TASK_SETTINGS (optional) - set-settings: a JSON object of 5.1 keys, e.g. {"tasks.instance.runs_per_day":100}; null resets a key
# @param RUNS_LIMIT (optional) - runs to list, 1..100; default 20
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd INSTANCE_TASK_CMD=create TASK_NAME="Issue triage" TASK_CRON="0 */2 * * *" TASK_TENANTS=t1 TASK_PROMPT_FILE=p.md ./run -a do_spl_instance_task
#------------------------------------------------------------------------------
do_spl_instance_task() {
  do_require_bin jq curl gcloud || return 1
  local cmd="${INSTANCE_TASK_CMD:-list}" body="" dry=1
  spl_require_cloud_env || return 1
  _spl_instance_task_args "$cmd" || return 1
  if [[ "$cmd" == create ]]; then body="$(_spl_instance_task_create_body)" || return 1; fi
  if [[ "$cmd" == list || "$cmd" == runs || "$cmd" == settings ]]; then dry=0
  elif spl_dry_run; then :
  else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  do_spl_cloud_cnf || return 1
  spl_hub_operator_url || return 1
  if (( dry )); then
    _spl_instance_task_dry "$cmd" "$body"
    return 0
  fi
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  case "$cmd" in
    list) _spl_instance_task_list ;;
    runs) _spl_instance_task_runs ;;
    create) _spl_instance_task_create "$body" ;;
    update) _spl_instance_task_update ;;
    delete) _spl_instance_task_delete ;;
    settings) _spl_instance_task_settings ;;
    set-settings) _spl_instance_task_set_settings ;;
  esac
}

# _spl_instance_task_args <cmd>: every refusal before cnf, gcloud or the hub.
_spl_instance_task_args() {
  local cmd="$1" id="${TASK_ID:-}" t
  case "$cmd" in list|runs|create|update|delete|settings|set-settings) ;; *)
    do_log "FATAL INSTANCE_TASK_CMD must be list, runs, create, update, delete, settings or set-settings, got: '$cmd'"; return 1 ;; esac
  if [[ "$cmd" == set-settings ]] && { [[ -z "${TASK_SETTINGS:-}" ]] || ! jq -e 'type == "object" and length > 0 and all(keys[]; startswith("tasks."))' <<<"${TASK_SETTINGS:-}" >/dev/null 2>&1; }; then
    do_log "FATAL set-settings needs TASK_SETTINGS, a JSON object of tasks.* keys, got: '${TASK_SETTINGS:-}'"; return 1
  fi
  if [[ -n "$id" || "$cmd" == update || "$cmd" == delete ]]; then
    [[ "$id" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
      || { do_log "FATAL TASK_ID must be a lower-case task uuid, got: '$id'"; return 1; }
  fi
  [[ -z "${RUNS_LIMIT:-}" || "${RUNS_LIMIT}" =~ ^([1-9][0-9]?|100)$ ]] || { do_log "FATAL RUNS_LIMIT must be 1..100, got: '${RUNS_LIMIT}'"; return 1; }
  [[ -z "${TASK_STATE:-}" || "$TASK_STATE" == on || "$TASK_STATE" == paused ]] || { do_log "FATAL TASK_STATE must be on or paused, got: '$TASK_STATE'"; return 1; }
  if [[ -n "${TASK_MAX_OBJECTS:-}" ]] && ! [[ "$TASK_MAX_OBJECTS" =~ ^[1-9][0-9]{0,2}$ ]] || (( ${TASK_MAX_OBJECTS:-1} > 500 )); then
    do_log "FATAL TASK_MAX_OBJECTS must be 1..500, got: '${TASK_MAX_OBJECTS}'"; return 1
  fi
  case "${TASK_SCOPE_OBJECT:-channel}" in channel|topic|message|issue) ;; *)
    do_log "FATAL TASK_SCOPE_OBJECT must be channel, topic, message or issue, got: '${TASK_SCOPE_OBJECT}'"; return 1 ;; esac
  for t in ${TASK_TENANTS:-}; do t="${t//,/}"; [[ -z "$t" ]] && continue; spl_require_tenant_slug "$t" || return 1; done
  [[ -z "${TASK_PROMPT_FILE:-}" || -r "$TASK_PROMPT_FILE" ]] || { do_log "FATAL TASK_PROMPT_FILE is not a readable file: '$TASK_PROMPT_FILE'"; return 1; }
  [[ "$cmd" == create ]] || return 0
  [[ -n "${TASK_NAME:-}" ]] || { do_log "FATAL create needs TASK_NAME"; return 1; }
  [[ -n "${TASK_CRON:-}" ]] || { do_log "FATAL create needs TASK_CRON (5 fields, e.g. \"0 */2 * * *\")"; return 1; }
  [[ -n "${TASK_TENANTS:-}" && -n "${TASK_TENANTS//[, ]/}" ]] || { do_log "FATAL create needs TASK_TENANTS: an empty list runs the task in EVERY workspace"; return 1; }
  [[ -n "$(_spl_instance_task_prompt)" ]] || { do_log "FATAL create needs TASK_PROMPT or TASK_PROMPT_FILE"; return 1; }
}

# _spl_instance_task_prompt: the prompt, TASK_PROMPT_FILE before TASK_PROMPT.
_spl_instance_task_prompt() {
  if [[ -n "${TASK_PROMPT_FILE:-}" ]]; then cat "$TASK_PROMPT_FILE"; else printf '%s' "${TASK_PROMPT:-}"; fi
}

# _spl_instance_task_list_json <csv>: a comma list as a JSON array of strings.
_spl_instance_task_list_json() {
  jq -cn --arg s "$1" '$s | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""))'
}

# _spl_instance_task_create_body: the POST body of a cron agent task.
_spl_instance_task_create_body() {
  local p
  p="$(_spl_instance_task_prompt)"
  jq -cn --arg name "$TASK_NAME" --arg cron "$TASK_CRON" --arg tz "${TASK_TZ:-UTC}" --arg prompt "$p" \
    --arg agent "${TASK_AGENT:-}" --arg obj "${TASK_SCOPE_OBJECT:-channel}" --arg q "${TASK_SCOPE_QUERY-name:scheduled-runs}" \
    --argjson n "${TASK_MAX_OBJECTS:-1}" --arg state "${TASK_STATE:-on}" \
    --argjson where "$(_spl_instance_task_list_json "${TASK_SCOPE_WHERE-scheduled-runs}")" \
    --argjson tenants "$(_spl_instance_task_list_json "$TASK_TENANTS")" \
    '{name: $name, scope_object: $obj, scope_where: (if $obj == "issue" then [] else $where end), scope_query: $q,
      max_objects: $n, trigger_kind: "cron", trigger_spec: {cron: $cron}, tz: $tz, action_kind: "agent",
      action_spec: ({prompt: $prompt} + (if $agent != "" then {agent: $agent} else {} end)),
      state: $state, tenants: $tenants}'
}

# _spl_instance_task_dry <cmd> <body>: print the request a write would send.
_spl_instance_task_dry() {
  local cmd="$1" body="$2"
  case "$cmd" in
    create) printf 'POST /v1/operator/tasks %s\n' "$body" ;;
    update) printf 'PUT /v1/operator/tasks/%s <the task as listed, with:%s>\n' "$TASK_ID" "$(_spl_instance_task_changes_desc)" ;;
    delete) printf 'DELETE /v1/operator/tasks/%s\n' "$TASK_ID" ;;
    set-settings) printf 'PUT /v1/operator/task-settings %s\n' "$(jq -c '{settings: .}' <<<"$TASK_SETTINGS")" ;;
  esac
  do_log "OK DRY_RUN would $cmd an instance task through $SPL_HUB_URL in $ENV as the env service account, the request above; sent nothing. Re-run with DRY_RUN=0."
}

# _spl_instance_task_changes_desc: the fields an update sets, for the dry run.
_spl_instance_task_changes_desc() {
  local v out=""
  for v in TASK_NAME TASK_CRON TASK_TZ TASK_TENANTS TASK_AGENT TASK_SCOPE_OBJECT TASK_SCOPE_WHERE TASK_SCOPE_QUERY TASK_MAX_OBJECTS TASK_STATE; do
    [[ -n "${!v:-}" ]] && out+=" $v=${!v}"
  done
  [[ -n "$(_spl_instance_task_prompt)" ]] && out+=" prompt($(_spl_instance_task_prompt | wc -c) bytes)"
  printf '%s' "${out:- nothing}"
}

# _spl_instance_task_ok <want> <what>: the last call answered <want>, else FAIL.
_spl_instance_task_ok() {
  [[ "$SPL_HUB_OP_STATUS" == "$1" ]] && return 0
  local detail
  detail="$(jq -r '.detail // .message // .error // empty' <<<"$SPL_HUB_OP_BODY" 2>/dev/null)"
  do_log "FAIL $2: http $SPL_HUB_OP_STATUS ${detail:-$SPL_HUB_OP_BODY}"
  return 1
}

# _spl_instance_task_row: one line per task of the listed JSON on stdin.
_spl_instance_task_row() {
  jq -r '.tasks[] | "\(.task_id) state=\(.state)\(if .paused_reason != "" then "(" + .paused_reason + ")" else "" end) next=\(.next_due_at // "-") \(.trigger_kind)=\(.trigger_spec.cron // .trigger_spec.interval_min // "-") tz=\(.tz) tenants=\(.tenants | join(",") | if . == "" then "ALL" else . end) name=\(.name)"'
}

# _spl_instance_task_list: GET /v1/operator/tasks, one line per task.
_spl_instance_task_list() {
  spl_hub_operator_call GET /v1/operator/tasks || return 1
  _spl_instance_task_ok 200 list || return 1
  local rows
  rows="$(_spl_instance_task_row <<<"$SPL_HUB_OP_BODY")" || { do_log "FAIL list: the answer is not a task list"; return 1; }
  [[ -n "$rows" ]] && printf '%s\n' "$rows"
  do_log "OK $(jq '.tasks | length' <<<"$SPL_HUB_OP_BODY") instance task(s) in $ENV"
}

# _spl_instance_task_runs: GET /v1/operator/task-runs, newest first.
_spl_instance_task_runs() {
  spl_hub_operator_call GET "/v1/operator/task-runs?limit=${RUNS_LIMIT:-20}${TASK_ID:+&task=$TASK_ID}" || return 1
  _spl_instance_task_ok 200 runs || return 1
  jq -r '.runs[] | "\(.started_at) \(.task_id) \(.tenant) outcome=\(.outcome) matched=\(.matched) agent=\(.agent_id) \(.error)"' <<<"$SPL_HUB_OP_BODY"
  do_log "OK $(jq '.runs | length' <<<"$SPL_HUB_OP_BODY") run(s) in $ENV"
}

# _spl_instance_task_get <id>: sets SPL_INSTANCE_TASK to the listed task, or fails.
_spl_instance_task_get() {
  spl_hub_operator_call GET /v1/operator/tasks || return 1
  _spl_instance_task_ok 200 "read $1" || return 1
  SPL_INSTANCE_TASK="$(jq -c --arg id "$1" '.tasks[] | select(.task_id == $id)' <<<"$SPL_HUB_OP_BODY")"
  [[ -n "$SPL_INSTANCE_TASK" ]] || { do_log "FAIL no live instance task $1 in $ENV"; return 1; }
}

# _spl_instance_task_create <body>: refuse a second live task of that name,
# POST it, then read it back from the list.
_spl_instance_task_create() {
  local body="$1" id
  spl_hub_operator_call GET /v1/operator/tasks || return 1
  _spl_instance_task_ok 200 list || return 1
  id="$(jq -r --arg n "$TASK_NAME" '[.tasks[] | select(.name == $n)][0].task_id // empty' <<<"$SPL_HUB_OP_BODY")"
  [[ -z "$id" ]] || { do_log "FAIL an instance task named '$TASK_NAME' already exists: $id (update it: INSTANCE_TASK_CMD=update TASK_ID=$id)"; return 1; }
  spl_hub_operator_call POST /v1/operator/tasks "$body" || return 1
  _spl_instance_task_ok 201 create || return 1
  id="$(jq -r '.task_id // empty' <<<"$SPL_HUB_OP_BODY")"
  _spl_instance_task_get "$id" || return 1
  _spl_instance_task_row <<<"{\"tasks\":[$SPL_INSTANCE_TASK]}"
  do_log "OK created instance task $id in $ENV, read back"
}

# _spl_instance_task_update: PUT replaces every editable field (taskBody.fill),
# so the body is the listed task with the TASK_* that are set laid over it.
_spl_instance_task_update() {
  _spl_instance_task_get "$TASK_ID" || return 1
  local body p=""
  p="$(_spl_instance_task_prompt)"
  body="$(jq -c --arg name "${TASK_NAME:-}" --arg cron "${TASK_CRON:-}" --arg tz "${TASK_TZ:-}" --arg prompt "$p" \
    --arg agent "${TASK_AGENT:-}" --arg obj "${TASK_SCOPE_OBJECT:-}" --arg q "${TASK_SCOPE_QUERY:-}" --arg n "${TASK_MAX_OBJECTS:-}" \
    --arg state "${TASK_STATE:-}" --arg where "${TASK_SCOPE_WHERE:-}" --arg tenants "${TASK_TENANTS:-}" '
    def csv: split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""));
    {name, template, scope_object, scope_where, scope_query, max_objects, trigger_kind, tz, action_kind,
     trigger_spec: (.trigger_spec | if (.at // "") | startswith("0001-") then del(.at) else . end),
     action_spec, tenants}
    | if $name != "" then .name = $name else . end
    | if $cron != "" then .trigger_kind = "cron" | .trigger_spec = {cron: $cron} else . end
    | if $tz != "" then .tz = $tz else . end
    | if $prompt != "" then .action_spec.prompt = $prompt else . end
    | if $agent != "" then .action_spec.agent = $agent else . end
    | if $obj != "" then .scope_object = $obj else . end
    | if $q != "" then .scope_query = $q else . end
    | if $n != "" then .max_objects = ($n | tonumber) else . end
    | if $where != "" then .scope_where = ($where | csv) else . end
    | if $tenants != "" then .tenants = ($tenants | csv) else . end
    | if $state != "" then .state = $state else . end' <<<"$SPL_INSTANCE_TASK")" || { do_log "FAIL update: the listed task did not parse"; return 1; }
  spl_hub_operator_call PUT "/v1/operator/tasks/$TASK_ID" "$body" || return 1
  _spl_instance_task_ok 200 update || return 1
  _spl_instance_task_get "$TASK_ID" || return 1
  _spl_instance_task_row <<<"{\"tasks\":[$SPL_INSTANCE_TASK]}"
  do_log "OK updated instance task $TASK_ID in $ENV, read back"
}

# _spl_instance_task_delete: soft delete (4.4), then the list no longer has it.
_spl_instance_task_delete() {
  spl_hub_operator_call DELETE "/v1/operator/tasks/$TASK_ID" || return 1
  _spl_instance_task_ok 204 delete || return 1
  spl_hub_operator_call GET /v1/operator/tasks || return 1
  _spl_instance_task_ok 200 "read back" || return 1
  if jq -e --arg id "$TASK_ID" 'any(.tasks[]; .task_id == $id)' <<<"$SPL_HUB_OP_BODY" >/dev/null; then
    do_log "FAIL delete $TASK_ID: the list still has it"; return 1
  fi
  do_log "OK deleted instance task $TASK_ID in $ENV: gone from the list (its row and runs stay 30 days)"
}

# _spl_instance_task_settings: GET /v1/operator/task-settings, key=value lines.
_spl_instance_task_settings() {
  spl_hub_operator_call GET /v1/operator/task-settings || return 1
  _spl_instance_task_ok 200 settings || return 1
  jq -r '.settings | to_entries[] | "\(.key)=\(.value | tojson)"' <<<"$SPL_HUB_OP_BODY"
  do_log "OK the instance task settings in force in $ENV"
}

# _spl_instance_task_set_settings: PUT the keys (the hub checks every value
# before it writes any), then each set key reads back as sent (null: any).
_spl_instance_task_set_settings() {
  local body bad
  body="$(jq -c '{settings: .}' <<<"$TASK_SETTINGS")"
  spl_hub_operator_call PUT /v1/operator/task-settings "$body" || return 1
  _spl_instance_task_ok 200 set-settings || return 1
  spl_hub_operator_call GET /v1/operator/task-settings || return 1
  _spl_instance_task_ok 200 "settings read back" || return 1
  bad="$(jq -r --argjson want "$TASK_SETTINGS" '.settings as $got | $want | to_entries[]
    | select(.value != null and $got[.key] != .value) | "\(.key)=\($got[.key] | tojson), sent \(.value | tojson)"' <<<"$SPL_HUB_OP_BODY")"
  [[ -z "$bad" ]] || { do_log "FAIL set-settings read back: $bad"; return 1; }
  jq -r --argjson want "$TASK_SETTINGS" '.settings as $got | $want | keys[] | "\(.)=\($got[.] | tojson)"' <<<"$SPL_HUB_OP_BODY"
  do_log "OK set $(jq 'length' <<<"$TASK_SETTINGS") instance task setting(s) in $ENV, read back"
}
