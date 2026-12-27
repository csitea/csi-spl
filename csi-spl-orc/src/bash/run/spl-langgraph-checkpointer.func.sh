#!/bin/bash
#------------------------------------------------------------------------------
# @description The LangGraph checkpointer in the hub's Postgres (SPL-9155, spec
# @description 157 section 4.16): PostgresSaver's tables, in their own schema
# @description `langgraph`, opened by the delivery-graph container.
# @description   LG_CMD=check  as the hub's runtime login (cnf hub.db_user):
# @description                 write one checkpoint, read it back on a second
# @description                 connection, delete it
# @description   LG_CMD=setup  as the schema owner (cnf hub.db_owner_user):
# @description                 create or upgrade the tables, let the runtime
# @description                 login read and write rows; safe to run again
# @description Not a hub migration: every hub deploy applies those to prd too,
# @description and prd waits for the owner's go.
# @description The Cloud SQL proxy runs inside the container's own network, so
# @description only that container reaches it. The login goes from Secret
# @description Manager to the container on stdin: never argv, a file or a log.
# @param ENV (required) - dev or prd
# @param LG_CMD (optional) - check (default) or setup
# @param DRY_RUN (optional) - 1 (default): print the plan, no cloud call; 0: do it
# @param LG_OWNER_GO (optional) - the message id of the owner's go; needed with ENV=prd and DRY_RUN=0
# @param CON_DELIVERY_GRAPH (optional) - the container; default con-csi-csi-spl-delivery-graph
# @param GCP_ACCOUNT (optional) - overrides the per-env project SA from its key (never the owner account)
# @example ENV=dev LG_CMD=setup DRY_RUN=0 ./run -a do_spl_langgraph_checkpointer
# @example ENV=dev DRY_RUN=0 ./run -a do_spl_langgraph_checkpointer
#------------------------------------------------------------------------------
do_spl_langgraph_checkpointer() {
  local cmd="${LG_CMD:-check}" con="${CON_DELIVERY_GRAPH:-con-csi-csi-spl-delivery-graph}" dry=1 role=runtime
  [[ "$cmd" == check || "$cmd" == setup ]] || { do_log "FATAL LG_CMD must be check or setup, got '$cmd'"; return 1; }
  do_require_bin yq docker python3 || return 1
  do_spl_cloud_cnf || return 1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local -a args=(check)
  [[ "$cmd" == check ]] || { role=owner; args=(setup "$SPL_DB_USER"); }
  if (( dry )); then
    do_log "INFO DRY_RUN would: $cmd the schema langgraph on $SPL_SQL_CONN/$SPL_DB_NAME with the $role login, in the container $con"
    do_log "OK DRY_RUN nothing was touched. Re-run with DRY_RUN=0."
    return 0
  fi
  [[ "$ENV" != prd || "${LG_OWNER_GO:-}" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] ||
    { do_log "FATAL ENV=prd needs the owner's go: LG_OWNER_GO=<the full id of the owner's message>"; return 1; }
  [[ "$(do_spl_cloud_provider)" == gcp ]] || { do_log "FATAL do_spl_langgraph_checkpointer needs Cloud SQL (provider gcp)"; return 1; }
  [[ "$(docker inspect -f '{{.State.Running}}' "$con" 2>/dev/null)" == true ]] ||
    { do_log "FATAL container $con does not run: cd csi-spl-orc && make do-setup-delivery-graph"; return 1; }
  do_require_bin gcloud || return 1
  do_gcp_pin_account "$SPL_CNF" && do_gcp_require_live_account "$GCP_ACCOUNT" || return 1

  local dsn port proxy="$SPL_ORG_APP-$ENV-langgraph-proxy-$$" rc=0
  dsn="$(spl_read_dsn "$role")"
  [[ -n "$dsn" ]] || { do_log "FATAL cannot read the $role DSN in $SPL_PROJECT as $GCP_ACCOUNT"; return 1; }
  port="$(spl_free_port)" && dsn="$(spl_local_dsn "$dsn" "$port")" ||
    { do_log "FATAL no free port, or the $role DSN is not the /cloudsql socket form"; return 1; }
  if spl_langgraph_proxy_start "$proxy" "$con" "$port"; then
    printf '%s' "$dsn" | docker exec -i -w "$PROJ_PATH/lib/python/delivery-graph" "$con" \
      .venv/bin/python -m delivery_graph.checkpointer "${args[@]}" || rc=1
  else
    rc=1
  fi
  docker stop "$proxy" >/dev/null 2>&1
  (( rc == 0 )) || { do_log "FAIL langgraph checkpointer $cmd on $SPL_DB_NAME ($ENV): see above"; return 1; }
  do_log "OK langgraph checkpointer $cmd on $SPL_DB_NAME ($ENV), in the container $con"
}

# spl_langgraph_proxy_start <name> <container> <port> -> the Cloud SQL proxy on
# 127.0.0.1:<port> inside the network of <container>; rc 0 once it listens. The
# access token travels in the environment, never argv. The caller stops <name>.
spl_langgraph_proxy_start() {
  local name="$1" con="$2" port="$3" token
  token="$(gcloud auth print-access-token --account="$GCP_ACCOUNT" 2>/dev/null)"
  [[ -n "$token" ]] || { do_log "FATAL no access token for $GCP_ACCOUNT"; return 1; }
  CSQL_PROXY_TOKEN="$token" docker run -d --rm --name "$name" --network "container:$con" -e CSQL_PROXY_TOKEN \
    "$SPL_SQL_PROXY_IMAGE" --address 127.0.0.1 --port "$port" "$SPL_SQL_CONN" >/dev/null ||
    { do_log "FATAL could not start $SPL_SQL_PROXY_IMAGE"; return 1; }
  for _ in $(seq 1 60); do
    [[ "$(docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null)" == true ]] || break
    docker exec "$con" bash -c "exec 3<>/dev/tcp/127.0.0.1/$port" 2>/dev/null && return 0
    sleep 0.5
  done
  do_log "FATAL the Cloud SQL proxy does not listen on port $port in $con:"
  docker logs --tail 5 "$name" 2>&1
  return 1
}
