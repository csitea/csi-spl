#!/bin/bash
#------------------------------------------------------------------------------
# @description Print the mesh access policy the owner pastes into the mesh
# @description vendor's console (SPL-7797, spec 058 third-box-tunnel-plan.md
# @description section 3.1, row A3). One rule only: a box that pulls
# @description (cnf env.box.mesh.tag_box) may reach the box that holds the
# @description login (tag_src) on the ssh port (port), nothing else and never
# @description the other way. Both tags are owned by the tailnet's admins.
# @description Read-only: prints JSON on stdout, touches nothing.
# @description Exit 0 printed, 2 a cnf value is not valid.
# @param MESH_ENV (optional) - the cnf env, default ENV, else prd
# @param MESH_CHECKOUT (optional) - the checkout whose rendered cnf is read, default this one
# @example ./run -a do_spl_box_mesh_policy
#------------------------------------------------------------------------------
do_spl_box_mesh_policy() {
  local src box port
  src="$(spl_mesh_cnf tag_src)"; box="$(spl_mesh_cnf tag_box)"; port="$(spl_mesh_cnf port)"
  spl_mesh_tag_ok "$src" && spl_mesh_tag_ok "$box" && [[ "$src" != "$box" ]] || {
    do_log "FATAL env.box.mesh.tag_src / tag_box must be two different tag:<word>, got '$src' / '$box'"; return 2; }
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || { do_log "FATAL env.box.mesh.port must be 1..65535, got '$port'"; return 2; }
  python3 - "$src" "$box" "$port" <<'PY'
import json, sys
src, box, port = sys.argv[1:4]
print(json.dumps({
    "tagOwners": {src: ["autogroup:admin"], box: ["autogroup:admin"]},
    "acls": [{"action": "accept", "src": [box], "dst": [f"{src}:{port}"]}],
}, indent=2))
PY
}
