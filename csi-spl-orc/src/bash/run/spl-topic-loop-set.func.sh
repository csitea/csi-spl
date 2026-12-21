#!/bin/bash
#------------------------------------------------------------------------------
# @description Switch ONE discussion loop (spec 182, rdb 0301) off, by its
# @description topic and loop id: the named form of the "Discussion loops…"
# @description dialog's pause (owner HUM-10 t1 3d25fd24, vote 8a51085e). The
# @description hub's PUT /v1/topics/{task_id}/loops/{loop_id} takes only a
# @description signed-in member session, so a box cannot call it; this writes
# @description the row the hub's store.PauseTopicLoops writes, for that one
# @description loop: state paused, its due times cleared. Through the Cloud SQL
# @description proxy as the env's project service account, in the workspace's
# @description own RLS scope (app.tenant_id), one transaction. A loop that is
# @description not in TOPIC is refused (exit 3), nothing written. set_by stays
# @description the loop's author; open views see the change on their next
# @description read (no topic_loops frame). LOOP_STATE=on is refused: a resume
# @description recomputes the due times (the hub's applyTopicLoopEdit), so
# @description resume a loop in the web UI. Prints the row before and after.
# @description DRY_RUN=1 (default) runs the same write and rolls it back.
# @param ENV (required) - dev or prd
# @param TENANT_ID (required) - the workspace slug, e.g. t1
# @param TOPIC (required) - the topic's task uuid (the ?topic= of the WUI URL)
# @param LOOP_ID (required) - the loop's uuid (topic_loops.loop_id)
# @param LOOP_STATE (optional) - off (default); on is refused (resume in the WUI)
# @param AGENT_ID (optional) - the acting agent (c-123, c-123@<box>); needed with DRY_RUN=0
# @param ORDERED_BY (optional) - the HUM-n who ordered it; needed with DRY_RUN=0
# @param OWNER_MSG_ID (optional) - the uuid of the owner's message that ordered it; needed with DRY_RUN=0
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd TENANT_ID=t1 TOPIC=<uuid> LOOP_ID=<uuid> DRY_RUN=0 AGENT_ID=c-123 ORDERED_BY=HUM-10 OWNER_MSG_ID=<uuid> ./run -a do_spl_topic_loop_set
#------------------------------------------------------------------------------
do_spl_topic_loop_set() {
  do_require_bin yq psql || return 1
  local uuid='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  local tenant="${TENANT_ID:-}" topic="${TOPIC:-}" loop="${LOOP_ID:-}" state="${LOOP_STATE:-off}" dry=1
  spl_require_tenant_slug "$tenant" || return 1
  [[ "$topic" =~ $uuid ]] || { do_log "FATAL TOPIC must be the topic's lowercase task uuid, got: '$topic'"; return 1; }
  [[ "$loop" =~ $uuid ]] || { do_log "FATAL LOOP_ID must be the loop's lowercase uuid, got: '$loop'"; return 1; }
  case "$state" in
    off) ;;
    on) do_log "FATAL LOOP_STATE=on is not done here: a resume recomputes the loop's due times in the hub; resume it in the web UI (Discussion loops…)"; return 1 ;;
    *) do_log "FATAL LOOP_STATE must be off (on: resume in the web UI), got: '$state'"; return 1 ;;
  esac
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  (( dry )) || _spl_agent_caps_set_who "${AGENT_ID:-}" "${ORDERED_BY:-}" "${OWNER_MSG_ID:-}" || return 1
  do_spl_cloud_cnf || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_TL_TENANT="$tenant" SPL_TL_TOPIC="$topic" SPL_TL_LOOP="$loop" SPL_TL_DRY="$dry" \
    SPL_TL_AGENT="${AGENT_ID:-dry-run}" SPL_TL_BY="${ORDERED_BY:-HUM-0}" SPL_TL_MSG="${OWNER_MSG_ID:-}" \
    spl_via_proxy _spl_topic_loop_set_run
}

# The pause and its read back: ONE transaction in the workspace's RLS scope,
# committed only when SPL_TL_DRY=0. Prints "before: ..." and "after: ..."
# rows, then "found=<0|1> other_topic=<0|1> written=<n> state=<s> committed=<t|f>".
_spl_topic_loop_set_run() {
  local out
  out="$(spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 \
    -v tenant="$SPL_TL_TENANT" -v topic="$SPL_TL_TOPIC" -v loop="$SPL_TL_LOOP" -v dry="$SPL_TL_DRY" <<'SQL'
BEGIN;
SELECT set_config('app.tenant_id', :'tenant', true) IS NOT NULL AS scoped \gset
SELECT count(*) FILTER (WHERE task_id = :'topic'::uuid) AS found, count(*) FILTER (WHERE task_id <> :'topic'::uuid) AS other
  FROM topic_loops WHERE tenant_id = :'tenant' AND loop_id = :'loop'::uuid \gset
SELECT format('before: loop=%s topic=%s state=%s triggers=%s set_by=%s next_due_at=%s daily_due_at=%s prompt=%s',
              loop_id, task_id, state, triggers, set_by, coalesce(next_due_at::text, '-'), coalesce(daily_due_at::text, '-'),
              left(regexp_replace(prompt, '\s+', ' ', 'g'), 80))
  FROM topic_loops WHERE tenant_id = :'tenant' AND task_id = :'topic'::uuid AND loop_id = :'loop'::uuid;
WITH u AS (
  UPDATE topic_loops SET state = 'paused', next_due_at = NULL, daily_due_at = NULL, idle_due_at = NULL, idle_post = NULL
   WHERE tenant_id = :'tenant' AND task_id = :'topic'::uuid AND loop_id = :'loop'::uuid AND state = 'on'
  RETURNING 1)
SELECT count(*) AS written FROM u \gset
SELECT coalesce((SELECT state FROM topic_loops WHERE tenant_id = :'tenant' AND task_id = :'topic'::uuid AND loop_id = :'loop'::uuid), '-') AS now_state \gset
SELECT format('after: loop=%s state=%s next_due_at=%s daily_due_at=%s idle_due_at=%s',
              loop_id, state, coalesce(next_due_at::text, '-'), coalesce(daily_due_at::text, '-'), coalesce(idle_due_at::text, '-'))
  FROM topic_loops WHERE tenant_id = :'tenant' AND task_id = :'topic'::uuid AND loop_id = :'loop'::uuid;
\if :dry
ROLLBACK;
\echo found=:found other_topic=:other written=:written state=:now_state committed=f
\else
COMMIT;
\echo found=:found other_topic=:other written=:written state=:now_state committed=t
\endif
SQL
  )" || { do_log "FATAL the loop write failed on $ENV (nothing was committed): $out"; return 1; }
  _spl_topic_loop_set_report "$out"
}

# _spl_topic_loop_set_report <psql output>: print the rows, judge the summary
# line. Exit 3 = the loop is not in the topic (or absent), 1 = no read back.
_spl_topic_loop_set_report() {
  local out="$1" line
  line="$(tail -n1 <<<"$out")"
  sed '$d' <<<"$out"
  if [[ "$line" != found=1\ * ]]; then
    if [[ "$line" == *" other_topic=1 "* ]]; then
      do_log "FATAL loop $SPL_TL_LOOP is not in topic $SPL_TL_TOPIC (it belongs to another topic of $SPL_TL_TENANT): nothing written"
    else
      do_log "FATAL no loop $SPL_TL_LOOP in topic $SPL_TL_TOPIC of $SPL_TL_TENANT on $ENV: nothing written"
    fi
    return 3
  fi
  [[ "$line" == *" state=paused "* ]] || { do_log "FATAL loop $SPL_TL_LOOP reads back not paused on $ENV: $line"; return 1; }
  if (( SPL_TL_DRY )); then
    do_log "OK DRY_RUN rolled back: loop $SPL_TL_LOOP of topic $SPL_TL_TOPIC -> off in $SPL_TL_TENANT on $ENV, $line. Re-run with DRY_RUN=0 AGENT_ID=<you> ORDERED_BY=<HUM-n> OWNER_MSG_ID=<uuid>."
  else
    do_log "OK loop $SPL_TL_LOOP of topic $SPL_TL_TOPIC -> off in $SPL_TL_TENANT on $ENV ($GCP_ACCOUNT, agent=$SPL_TL_AGENT, ordered_by=$SPL_TL_BY, owner_msg=$SPL_TL_MSG): $line"
  fi
}
