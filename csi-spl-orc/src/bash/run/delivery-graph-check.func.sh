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
# @description ./run -a do_delivery_graph_export, never a hand edit. A
# @description container that does not run is refused with the make command
# @description that starts it. Read-only.
# @param CON_DELIVERY_GRAPH (optional) - the container; default con-csi-csi-spl-delivery-graph
# @example ./run -a do_delivery_graph_check
# @example CON_DELIVERY_GRAPH=c123-delivery-graph ./run -a do_delivery_graph_check
#------------------------------------------------------------------------------
do_delivery_graph_check() {
  local con="${CON_DELIVERY_GRAPH:-con-csi-csi-spl-delivery-graph}"
  [[ "$(docker inspect -f '{{.State.Running}}' "$con" 2>/dev/null)" == true ]] || {
    do_log "FATAL container $con does not run: cd csi-spl-orc && make do-setup-delivery-graph"
    return 1
  }
  (cd "$PROJ_PATH" && make -s do-delivery-graph-test CON_DELIVERY_GRAPH="$con") || {
    do_log "FAIL delivery-graph: a generated file drifts from graph.py or a test fails (above); regenerate with ./run -a do_delivery_graph_export"
    return 1
  }
  do_log "OK delivery-graph: delivery_flow.dot and AGENTS_WORKFLOW.md match graph.py, every test passes"
}
