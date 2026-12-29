#!/bin/bash
#------------------------------------------------------------------------------
# @description Fail when a generated file of the delivery graph drifts from
# @description graph.py (spec 211 section 2): delivery_flow.dot, or the
# @description version line, dot block or node table of
# @description csi-spl-doc/doc/md/AGENTS_WORKFLOW.md (a hand edit there), or
# @description when the topology changed and GRAPH_VERSION did not. Wraps
# @description make do-delivery-graph-test in the delivery-graph container:
# @description pytest at 100% branch coverage (which holds the drift tests),
# @description ruff, ruff format --check, mypy. The fix of a drift is
# @description ./run -a do_delivery_graph_export, never a hand edit.
# @description Nothing to start first: when the default container does not run,
# @description the check starts one of its own from this tree (make
# @description do-setup-delivery-graph under the prefix con-csi-csi-spl-dgcheck)
# @description and removes it and its volumes at the end, also after a
# @description failure or a Ctrl-C; the box's shared stack is never touched.
# @description Its own, because an image and a venv hold the path of the tree
# @description that made them and break in another tree. Only the image stays.
# @description One such run at a time per box; a second one waits.
# @description A container named in CON_DELIVERY_GRAPH is never started: one
# @description that does not run is refused with the make command.
# @param CON_DELIVERY_GRAPH (optional) - a running container to use; default con-csi-csi-spl-delivery-graph, or one of its own when that does not run
# @param DELIVERY_GRAPH_LOCK (optional) - the lock file; default infra/delivery-graph-check.lock in this box's state dir
# @param DELIVERY_GRAPH_LOCK_WAIT_S (optional) - seconds to wait for another run, default 1800
# @example ./run -a do_delivery_graph_check
# @example CON_DELIVERY_GRAPH=c123-delivery-graph ./run -a do_delivery_graph_check
#------------------------------------------------------------------------------
do_delivery_graph_check() {
  local con="${CON_DELIVERY_GRAPH:-con-csi-csi-spl-delivery-graph}"
  if [[ "$(docker inspect -f '{{.State.Running}}' "$con" 2>/dev/null)" == true ]]; then
    _dg_check_run "$con"
  elif [[ -z "${CON_DELIVERY_GRAPH:-}" ]]; then
    do_log "INFO container $con does not run: starting one for this check"
    _dg_check_own con-csi-csi-spl-dgcheck
  else
    do_log "FATAL container $con does not run: cd csi-spl-orc && make do-setup-delivery-graph"
    return 1
  fi
}

# _dg_check_run <running container>: the check itself
_dg_check_run() {
  (cd "$PROJ_PATH" && make -s do-delivery-graph-test CON_DELIVERY_GRAPH="$1") || {
    do_log "FAIL delivery-graph: a generated file drifts from graph.py or a test fails (above); regenerate with ./run -a do_delivery_graph_export"
    return 1
  }
  do_log "OK delivery-graph: delivery_flow.dot and AGENTS_WORKFLOW.md match graph.py, every test passes"
}

# _dg_check_own <prefix>: the check in a container of its own, under the box's
# lock. A subshell: its EXIT trap removes the container on every way out, and
# only then does the lock go. What a killed run left is removed first.
_dg_check_own() (
  prefix="$1" lock="${DELIVERY_GRAPH_LOCK:-}" wait_s="${DELIVERY_GRAPH_LOCK_WAIT_S:-1800}"
  [[ -n "$lock" ]] || spl_var_app_subdir lock infra/delivery-graph-check.lock || return 1
  (umask 0002; mkdir -p "${lock%/*}" && : >>"$lock") && exec {fd}>>"$lock" ||
    { do_log "FATAL cannot open the lock $lock"; return 1; }
  flock -n "$fd" || {
    do_log "INFO another delivery-graph check runs on this box: waiting for it, at most ${wait_s}s"
    flock -w "$wait_s" "$fd" || { do_log "FATAL the other delivery-graph check still runs after ${wait_s}s ($lock)"; return 1; }
  }
  trap '_dg_check_remove "$prefix"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  _dg_check_remove "$prefix"
  [[ "$(docker image inspect -f '{{.Config.WorkingDir}}' img-csi-spl-delivery-graph 2>/dev/null)" == "$PROJ_PATH/lib/python/delivery-graph" ]] ||
    do_log "INFO no image built from this tree yet: building it first takes some minutes"
  (cd "$PROJ_PATH" && make -s do-setup-delivery-graph CON_PREFIX="$prefix" COMPOSE_PROJECT_NAME="$prefix") ||
    { do_log "FATAL the delivery-graph container did not start (above)"; return 1; }
  _dg_check_run "$prefix-delivery-graph"
)

# _dg_check_remove <prefix>: the check's own container and the volumes of its
# compose project, if there (compose makes every volume the file names)
_dg_check_remove() {
  local -a vols
  docker rm -f "$1-delivery-graph" >/dev/null 2>&1
  mapfile -t vols < <(docker volume ls -q --filter "label=com.docker.compose.project=$1" 2>/dev/null)
  (( ${#vols[@]} == 0 )) || docker volume rm -f "${vols[@]}" >/dev/null 2>&1
  return 0
}
