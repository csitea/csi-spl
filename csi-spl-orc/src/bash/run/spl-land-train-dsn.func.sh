#!/bin/bash
#------------------------------------------------------------------------------
# The way of the land train on LangGraph to the hub Postgres that keeps its
# checkpoints (SPL-9156, spec 157 section 4.17); called by
# spl-land-train-graph.func.sh.
#------------------------------------------------------------------------------

# One name per environment, not per run: the lock <state>/lock lets one train run
# on a box, so a proxy of that name is one a killed pass left.
_spl_land_train_graph_proxy() { echo "csi-spl-$LT_GRAPH-land-train-proxy"; }

# _spl_land_train_graph_dsn - the runtime login's DSN, through a Cloud SQL proxy
# started in the container's network, on stdout; every message on stderr.
_spl_land_train_graph_dsn() {
  local ENV="$LT_GRAPH" SPL_CNF="" dsn port name; export ENV SPL_CNF
  name="$(_spl_land_train_graph_proxy)"
  {
    do_spl_cloud_cnf || return 1
    [[ "$(docker inspect -f '{{.State.Running}}' "$LT_GRAPH_CON" 2>/dev/null)" == true ]] ||
      { do_log "FATAL container $LT_GRAPH_CON does not run: cd csi-spl-orc && make do-setup-delivery-graph"; return 1; }
    do_gcp_pin_account "$SPL_CNF" && do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
    dsn="$(spl_read_dsn runtime)" && port="$(spl_free_port)" && dsn="$(spl_local_dsn "$dsn" "$port")" ||
      { do_log "FATAL cannot read the runtime DSN of $LT_GRAPH as $GCP_ACCOUNT"; return 1; }
    docker rm -f "$name" >/dev/null 2>&1 || true
    spl_langgraph_proxy_start "$name" "$LT_GRAPH_CON" "$port" || { docker rm -f "$name" >/dev/null 2>&1; return 1; }
  } >&2
  echo "$dsn"
}
