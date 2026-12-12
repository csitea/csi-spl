#!/bin/bash
#------------------------------------------------------------------------------
# @description Check THIS box's mesh path to its peer, read-only (SPL-7797,
# @description spec 058 third-box-tunnel-plan.md sections 2 and 5.1, row A2).
# @description In order, the first failure ends it with its own exit:
# @description   3 the mesh client is not installed;
# @description   4 the client is not up (the owner has not approved this box:
# @description     the URL to send him is printed when the client has one);
# @description   5 the peer (MESH_PEER, or the host of LAPTOP_MOVE_SSH on a
# @description     laptop box) is not on the mesh;
# @description   6 `ip route get <peer>` does not leave through the mesh
# @description     device (cnf env.box.mesh.dev): a local route (a docker
# @description     bridge) takes the peer's address;
# @description   7 the clash: a route on the mesh device outside the mesh
# @description     range (env.box.mesh.cidr), e.g. a 192.168.0.0/20 route;
# @description   8 a docker network inside the mesh range;
# @description   9 (MESH_ROLE=box) one read-only `fstat` of the login through
# @description     laptop-login-peer.sh fails: the pull would not work.
# @description It also prints the node key's expiry. Exit 0 = the path works.
# @param MESH_ROLE (optional) - box (default; the pull probe runs) or src (no probe)
# @param MESH_PEER (optional) - the peer's mesh name or address; default the host of LAPTOP_MOVE_SSH
# @param LAPTOP_ENV_FILE (optional) - a laptop box's config, default /etc/spl-laptop-box/laptop-box.env
# @param MESH_ENV (optional) - the cnf env, default ENV, else prd
# @param MESH_CHECKOUT (optional) - the checkout whose cnf is read, default this one
# @param MESH_PROBE_CMD (tests) - the pull probe, default laptop-login-peer.sh <dest> fstat <login file>
# @example ./run -a do_spl_box_mesh_check
# @example ./run -a do_spl_box_mesh_check --mesh-role src --mesh-peer <box tag>
#------------------------------------------------------------------------------
do_spl_box_mesh_check() {
  local role="${MESH_ROLE:-box}" peer="${MESH_PEER:-}" dev cidr dest="" st ip pip rc=0
  [[ "$role" =~ ^(src|box)$ ]] || { do_log "FATAL MESH_ROLE must be src or box, got '$role'"; return 2; }
  dev="$(spl_mesh_cnf dev)"; cidr="$(spl_mesh_cnf cidr)"
  [[ "$dev" =~ ^[A-Za-z0-9_.-]+$ ]] && spl_mesh_net "$cidr" >/dev/null || { do_log "FATAL env.box.mesh.dev / cidr are not set: '$dev' / '$cidr'"; return 2; }
  [[ "$role" == box ]] && dest="$(spl_laptop_env_get "${LAPTOP_ENV_FILE:-/etc/spl-laptop-box/laptop-box.env}" LAPTOP_MOVE_SSH 2>/dev/null)"
  [[ -n "$peer" ]] || peer="${dest#*@}"
  [[ "$peer" =~ ^[A-Za-z0-9.-]+$ ]] || { do_log "FATAL no peer: set MESH_PEER (or LAPTOP_MOVE_SSH in the laptop box's config)"; return 2; }
  command -v tailscale >/dev/null || { do_log "FAIL the mesh client is not installed: run do_spl_box_mesh_join"; return 3; }
  st="$(mktemp)" || return 1
  tailscale status --json >"$st" 2>/dev/null
  spl_mesh_check_up "$st" || { rc=$?; rm -f "$st"; return $rc; }
  ip="$(spl_mesh_status_get "$st" ip)"; pip="$(spl_mesh_status_get "$st" "peer:$peer")"
  [[ -n "$pip" ]] || pip="$peer"
  spl_mesh_inside "$pip" "$cidr" || { rm -f "$st"; do_log "FAIL the peer '$peer' is not on the mesh (no $cidr address)"; return 5; }
  do_log "OK on the mesh as $ip; the peer $peer is $pip; key expiry: $(spl_mesh_status_get "$st" expiry)"
  rm -f "$st"
  spl_mesh_check_routes "$pip" "$dev" "$cidr" || return $?
  [[ "$role" == box ]] || { do_log "OK the mesh path to $peer works (role src: no pull probe)"; return 0; }
  [[ -n "$dest" ]] || dest="$(spl_mesh_probe_dest "$peer")"
  local -a probe=(bash "$PROJ_PATH/src/bash/features/laptop-box/laptop-login-peer.sh" "$dest" fstat .claude/.credentials.json)
  [[ -z "${MESH_PROBE_CMD:-}" ]] || probe=(bash -c "$MESH_PROBE_CMD" _ "$dest")
  "${probe[@]}" >/dev/null 2>&1 || {
    do_log "FAIL the login probe to $dest failed: is the login key granted there (do_spl_laptop_box_login_grant)?"; return 9; }
  do_log "OK the mesh path to $peer works and the login pull is served"
}

# spl_mesh_check_up <status json>: exit 0 when the client is up, else 4 with
# the approval URL when it has one.
spl_mesh_check_up() {
  local s; s="$(spl_mesh_status_get "$1" state)"
  [[ "$s" == Running ]] && return 0
  local u; u="$(spl_mesh_status_get "$1" url)"
  do_log "FAIL the mesh client is not up (state '${s:-unknown}')${u:+: the owner approves $u}"
  return 4
}

# spl_mesh_check_routes <peer ip> <dev> <cidr>: the peer is reached through
# the mesh device (6), no route on it leaves the mesh range (7), no docker
# network sits in it (8).
spl_mesh_check_routes() {
  local pip="$1" dev="$2" cidr="$3" r p n
  r="$(ip route get "$pip" 2>/dev/null | sed -n 1p)"
  [[ " $r " == *" dev $dev "* ]] || { do_log "FAIL ip route get $pip leaves through '${r:-no route}', not $dev: a local route (a docker bridge?) takes the peer"; return 6; }
  while read -r -a p; do
    n="${p[0]}"; [[ "$n" =~ ^(local|broadcast|unicast|multicast|anycast|throw|unreachable|blackhole|prohibit|nat)$ ]] && n="${p[1]:-}"
    [[ "$n" == *:* ]] && continue
    [[ "$n" == default ]] && n=0.0.0.0/0
    spl_mesh_net "$n" >/dev/null || continue
    spl_mesh_inside "$n" "$cidr" || { do_log "FAIL the clash: route $n is on $dev, outside the mesh range $cidr (plan section 2): remove it, never accept routes"; return 7; }
  done < <(ip route show table all dev "$dev" 2>/dev/null)
  command -v docker >/dev/null || { do_log "OK routes: $pip via $dev, nothing on $dev outside $cidr (no docker)"; return 0; }
  # shellcheck disable=SC2046 # one id per word
  for n in $(docker network inspect --format '{{range .IPAM.Config}}{{.Subnet}} {{end}}' $(docker network ls -q 2>/dev/null) 2>/dev/null); do
    spl_mesh_net "$n" >/dev/null && spl_mesh_overlap "$n" "$cidr" && { do_log "FAIL docker network $n is inside the mesh range $cidr"; return 8; }
  done
  do_log "OK routes: $pip via $dev, nothing on $dev outside $cidr, no docker network in it"
}

# spl_mesh_probe_dest <peer>: <the fleet's agent user>@<peer> (cnf), for a
# check run with MESH_PEER on a box with no laptop config.
spl_mesh_probe_dest() {
  local u; u="$(spl_laptop_cnf_get "${MESH_CHECKOUT:-$APP_PATH}" "${MESH_ENV:-${ENV:-prd}}" env.steps.060-gcp-vm-satellite.box_agent_user)"
  echo "${u:-$USER}@$1"
}
