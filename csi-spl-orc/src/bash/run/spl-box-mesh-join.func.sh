#!/bin/bash
#------------------------------------------------------------------------------
# @description Put THIS box on the fleet's mesh, or take it off (SPL-7797,
# @description spec 058 third-box-tunnel-plan.md section 3.1, row A1): the path
# @description a box behind a home NAT pulls the fleet's Claude login over.
# @description MESH_ROLE=src on the box that holds the login (tag
# @description env.box.mesh.tag_src), MESH_ROLE=box on the box that pulls it
# @description (tag_box). As root it:
# @description   1. adds the vendor's signed apt repo (cnf env.box.mesh.apt_repo,
# @description      <distro>/<codename> of this Debian or Ubuntu box);
# @description   2. installs the client through do_box_pkg_install (recorded);
# @description   3. runs `tailscale up` with the fixed flags: the tag, no routes
# @description      taken or offered, no mesh DNS, no exit node, no mesh ssh,
# @description      --reset, the box tag as its name; it prints the URL the
# @description      owner opens to approve the device and waits up_timeout.
# @description No auth key is taken: nothing secret on a command line or in a
# @description log. A box already on the mesh with its tag is left as it is.
# @description MESH_CMD=leave: logout, purge the client, drop the repo.
# @description Dry run unless DRY_RUN=0 (the plan only, nothing run).
# @description Exit 0 on the mesh (or off it), 2 usage, 3 not Debian/Ubuntu,
# @description 4 waiting for the owner's approval (the URL is printed: run it
# @description again once approved), 1 a step failed.
# @param MESH_ROLE (optional) - src or box; needed for a join
# @param MESH_CMD (optional) - join (default) or leave
# @param MESH_HOSTNAME (optional) - the device's mesh name, default the box tag (spl_box_name)
# @param MESH_ENV (optional) - the cnf env, default ENV, else prd
# @param MESH_CHECKOUT (optional) - the checkout whose cnf and csi-spl-iac are used, default this one
# @param AGENT_ID (optional) - who installs, journaled by do_box_pkg_install, default mesh-<name>
# @param DRY_RUN (optional) - 1 (default) or 0
# @param MESH_OS_RELEASE / MESH_ROOT_RUN / MESH_PKG_CMD / MESH_NO_SUDO (tests) - the os-release file, the root runner, the package step, no sudo before tailscale up
# @example ./run -a do_spl_box_mesh_join --mesh-role src
# @example ./run -a do_spl_box_mesh_join --mesh-role box --dry-run 0
#------------------------------------------------------------------------------
do_spl_box_mesh_join() {
  local cmd="${MESH_CMD:-join}" role="${MESH_ROLE:-}" name tag os dry=1 co="${MESH_CHECKOUT:-$APP_PATH}"
  [[ "$cmd" =~ ^(join|leave)$ ]] || { do_log "FATAL MESH_CMD must be join or leave, got '$cmd'"; return 2; }
  [[ "$cmd" == leave || "$role" =~ ^(src|box)$ ]] || { do_log "FATAL MESH_ROLE must be src or box, got '$role'"; return 2; }
  name="${MESH_HOSTNAME:-$(spl_box_name 2>/dev/null)}"
  spl_laptop_box_tag_ok "$name" || { do_log "FATAL MESH_HOSTNAME must be a box tag, got '$name'"; return 2; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 2; dry=0; fi
  os="$(spl_mesh_os "${MESH_OS_RELEASE:-/etc/os-release}")" || { do_log "FATAL not a Debian or Ubuntu box: the mesh client is installed from its apt repo"; return 3; }
  [[ "$cmd" == leave ]] && { spl_mesh_leave "$dry"; return $?; }
  tag="$(spl_mesh_cnf "tag_$role")"
  spl_mesh_tag_ok "$tag" || { do_log "FATAL env.box.mesh.tag_$role is not a tag:<word>: '$tag'"; return 2; }
  local repo to; repo="$(spl_mesh_cnf apt_repo)"; to="$(spl_mesh_cnf up_timeout)"
  [[ "$repo" =~ ^https://[A-Za-z0-9./-]+$ ]] || { do_log "FATAL env.box.mesh.apt_repo must be an https URL, got '$repo'"; return 2; }
  [[ "$to" =~ ^[0-9]+[smh]$ ]] || { do_log "FATAL env.box.mesh.up_timeout must be <n>s|m|h, got '$to'"; return 2; }
  local -a up; mapfile -t up < <(spl_mesh_up_args "$tag" "$name" "$to")
  if (( dry )); then
    do_log "INFO DRY_RUN would run as root:"; spl_mesh_repo_cmds "$repo" "$os" | sed 's/^/    /'
    do_log "INFO DRY_RUN then: $(spl_mesh_pkg_line "$co" "$name") and systemctl enable --now tailscaled"
    do_log "INFO DRY_RUN then: tailscale ${up[*]}"
    do_log "OK DRY_RUN nothing was touched. Re-run with --dry-run 0."
    return 0
  fi
  spl_mesh_joined "$tag" && return 0
  local -a root=("${MESH_ROOT_RUN:-_spool_root_run_as_root}")
  command -v tailscale >/dev/null || {
    local -a rc_; mapfile -t rc_ < <(spl_mesh_repo_cmds "$repo" "$os")
    "${root[@]}" "${rc_[@]}" || { do_log "FATAL could not add the mesh client's apt repo"; return 1; }
    "${root[@]}" "${MESH_PKG_CMD:-$(spl_mesh_pkg_line "$co" "$name")}" || { do_log "FATAL could not install the mesh client (do_box_pkg_install)"; return 1; }
  }
  "${root[@]}" "systemctl enable --now tailscaled" || { do_log "FATAL could not start tailscaled"; return 1; }
  spl_mesh_up "$tag" "${up[@]}"
}

# spl_mesh_repo_cmds <repo> "<distro> <codename>": the root commands that add
# the vendor's signed apt repo (curl first on a box without it).
spl_mesh_repo_cmds() {
  local d c; read -r d c <<<"$2"
  echo "command -v curl >/dev/null || { DEBIAN_FRONTEND=noninteractive apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates; }"
  echo "install -d -m 0755 /usr/share/keyrings && curl -fsSL '$1/$d/$c.noarmor.gpg' -o /usr/share/keyrings/tailscale-archive-keyring.gpg"
  echo "curl -fsSL '$1/$d/$c.tailscale-keyring.list' -o /etc/apt/sources.list.d/tailscale.list && DEBIAN_FRONTEND=noninteractive apt-get update -q"
}

# spl_mesh_pkg_line <checkout> <name>: the recorded install of the client.
spl_mesh_pkg_line() {
  echo "cd '$1/csi-spl-iac' && BOX_PKG=tailscale BOX_PKG_REASON='the fleet mesh (SPL-7797)' AGENT_ID='${AGENT_ID:-mesh-$2}' DRY_RUN=0 ./run -a do_box_pkg_install"
}

# spl_mesh_joined <tag>: exit 0 when this box is already up on the mesh with
# its tag (a second run changes nothing).
spl_mesh_joined() {
  command -v tailscale >/dev/null || return 1
  local f; f="$(mktemp)" || return 1
  tailscale status --json >"$f" 2>/dev/null
  if [[ "$(spl_mesh_status_get "$f" state)" == Running && " $(spl_mesh_status_get "$f" tags) " == *" $1 "* ]]; then
    do_log "OK already on the mesh as $(spl_mesh_status_get "$f" ip) with $1: nothing to do"
    rm -f "$f"; return 0
  fi
  rm -f "$f"; return 1
}

# spl_mesh_up <tag> <up words...>: `tailscale up` as root, its output shown as
# it comes (the approval URL), then the verdict.
spl_mesh_up() {
  local tag="$1" out rc url; shift
  out="$(mktemp)" || return 1
  do_log "INFO joining the mesh as $tag: the owner opens the URL below to approve this box"
  local -a su=(); (( EUID == 0 )) || [[ -n "${MESH_NO_SUDO:-}" ]] || su=(sudo -n)
  "${su[@]}" tailscale "$@" 2>&1 | tee "$out"
  rc=${PIPESTATUS[0]}
  url="$(grep -m 1 -oE 'https://[^[:space:]]+' "$out")"
  rm -f "$out"
  (( rc == 0 )) && { do_log "OK on the mesh as $tag"; return 0; }
  [[ -n "$url" ]] && { do_log "WAIT the owner has not approved this box yet: send him $url, then run the same line again"; return 4; }
  do_log "FATAL tailscale up failed (exit $rc)"; return 1
}

# spl_mesh_leave <dry>: logout, purge the client, drop the repo and its key.
spl_mesh_leave() {
  local -a c=("tailscale logout || true" "DEBIAN_FRONTEND=noninteractive apt-get purge -y tailscale"
    "rm -f /etc/apt/sources.list.d/tailscale.list /usr/share/keyrings/tailscale-archive-keyring.gpg")
  if (( $1 )); then
    do_log "INFO DRY_RUN would run as root:"; printf '    %s\n' "${c[@]}"
    do_log "OK DRY_RUN nothing was touched. Re-run with --dry-run 0; then delete the device in the mesh console."
    return 0
  fi
  "${MESH_ROOT_RUN:-_spool_root_run_as_root}" "${c[@]}" || return 1
  do_log "OK off the mesh: delete this device in the mesh console too"
}
