#!/bin/bash
#------------------------------------------------------------------------------
# @description Write the delivery graph's generated files from graph.py (spec
# @description 211 section 2): delivery_flow.dot, and the version line, the
# @description dot block and the node table of
# @description csi-spl-doc/doc/md/AGENTS_WORKFLOW.md (the prose around them is
# @description kept; a missing file is written whole). Wraps
# @description make do-delivery-graph-export-dot, which runs in the
# @description delivery-graph container, nothing on the host, and renders the
# @description DOT with dot -Tsvg. Prints which of the two files changed:
# @description commit them with the graph change. A container that does not
# @description run is refused with the make command that starts it.
# @param CON_DELIVERY_GRAPH (optional) - the container; default con-csi-csi-spl-delivery-graph
# @example ./run -a do_delivery_graph_export
# @example CON_DELIVERY_GRAPH=c123-delivery-graph ./run -a do_delivery_graph_export
#------------------------------------------------------------------------------
do_delivery_graph_export() {
  local con="${CON_DELIVERY_GRAPH:-con-csi-csi-spl-delivery-graph}" changed
  local files=(csi-spl-orc/lib/python/delivery-graph/delivery_graph/delivery_flow.dot
    csi-spl-doc/doc/md/AGENTS_WORKFLOW.md)
  _dg_export_running "$con" || {
    do_log "FATAL container $con does not run: cd csi-spl-orc && make do-setup-delivery-graph"
    return 1
  }
  (cd "$PROJ_PATH" && make -s do-delivery-graph-export-dot CON_DELIVERY_GRAPH="$con") \
    || { do_log "FAIL delivery-graph export in $con"; return 1; }
  changed="$(git -C "$PROJ_PATH/.." status --porcelain -- "${files[@]}")"
  if [[ -n "$changed" ]]; then
    do_log "OK delivery-graph exported; changed, commit them with the graph change:"
    printf '%s\n' "$changed"
  else
    do_log "OK delivery-graph exported; ${files[*]} unchanged"
  fi
}

# _dg_export_running <container>: 0 when it runs.
_dg_export_running() {
  [[ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" == true ]]
}
