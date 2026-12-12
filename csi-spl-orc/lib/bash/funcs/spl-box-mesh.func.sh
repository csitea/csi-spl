#!/bin/bash
#------------------------------------------------------------------------------
# Helpers of the box mesh (SPL-7797, spec 058 third-box-tunnel-plan.md): a box
# behind a home NAT pulls the fleet's Claude login from the box that holds it
# over a hosted mesh (Tailscale). Shared by do_spl_box_mesh_join, _check,
# _policy and _paste. The cnf block is env.box.mesh; it is read from the
# rendered <checkout>/csi-spl-cnf/csi-spl/<env>.env.json with python3
# (spl_laptop_cnf_get), so a fresh box needs no yq.
#------------------------------------------------------------------------------

# spl_mesh_cnf <key>: one value of env.box.mesh, from MESH_CHECKOUT (default
# APP_PATH) and MESH_ENV (default ENV, else prd). Empty when absent.
spl_mesh_cnf() {
  declare -F spl_laptop_cnf_get >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-laptop-box.func.sh"
  spl_laptop_cnf_get "${MESH_CHECKOUT:-$APP_PATH}" "${MESH_ENV:-${ENV:-prd}}" "env.box.mesh.$1"
}

# spl_mesh_tag_ok <tag>: a mesh ACL tag, tag:<lower-case word>.
spl_mesh_tag_ok() {
  [[ "${1:-}" =~ ^tag:[a-z0-9][a-z0-9-]{0,62}$ ]]
}

# spl_mesh_ip2int <a.b.c.d>: the IPv4 address as one integer (exit 2: not one).
spl_mesh_ip2int() {
  local IFS=. o; local -a p
  read -ra p <<<"${1:-}"
  (( ${#p[@]} == 4 )) || return 2
  for o in "${p[@]}"; do [[ "$o" =~ ^[0-9]{1,3}$ ]] && (( 10#$o <= 255 )) || return 2; done
  echo $(( (10#${p[0]} << 24) | (10#${p[1]} << 16) | (10#${p[2]} << 8) | 10#${p[3]} ))
}

# spl_mesh_net <a.b.c.d[/n]>: "<network int> <prefix len>" of an IPv4 prefix
# (a bare address is a /32). Exit 2: not an IPv4 prefix.
spl_mesh_net() {
  local a="${1%/*}" n=32 i
  [[ "$1" == */* ]] && n="${1#*/}"
  [[ "$n" =~ ^[0-9]{1,2}$ ]] && (( 10#$n <= 32 )) || return 2
  n=$(( 10#$n ))
  i="$(spl_mesh_ip2int "$a")" || return 2
  (( n == 0 )) && { echo "0 0"; return 0; }
  echo "$(( i & ((0xFFFFFFFF << (32 - n)) & 0xFFFFFFFF) )) $n"
}

# spl_mesh_overlap <prefix> <prefix>: exit 0 when the two IPv4 prefixes share
# an address (one contains the other), 1 when not, 2 when one is not a prefix.
spl_mesh_overlap() {
  local a b na la nb lb l m
  a="$(spl_mesh_net "$1")" && b="$(spl_mesh_net "$2")" || return 2
  read -r na la <<<"$a"; read -r nb lb <<<"$b"
  l=$(( la < lb ? la : lb ))
  (( l == 0 )) && return 0
  m=$(( (0xFFFFFFFF << (32 - l)) & 0xFFFFFFFF ))
  (( (na & m) == (nb & m) ))
}

# spl_mesh_inside <prefix> <cidr>: exit 0 when the IPv4 prefix lies inside cidr.
spl_mesh_inside() {
  local a b na la nb lb
  a="$(spl_mesh_net "$1")" && b="$(spl_mesh_net "$2")" || return 2
  read -r na la <<<"$a"; read -r nb lb <<<"$b"
  (( la >= lb )) && spl_mesh_overlap "$1" "$2"
}

# spl_mesh_up_args <tag> <hostname> <timeout>: the `tailscale up` words, one
# per line. Fixed (plan section 3.1): the tag, no routes taken or offered, no
# mesh DNS, no exit node, no mesh ssh (plain OpenSSH keeps the forced-command
# key); --reset so a second run sets exactly these. No auth key, ever: the
# device joins by the URL the owner approves.
spl_mesh_up_args() {
  printf '%s\n' up --reset "--advertise-tags=$1" --accept-routes=false --accept-dns=false "--hostname=$2" "--timeout=$3"
}

# spl_mesh_os <os-release file>: "<distro> <codename>" of a Debian or Ubuntu
# box, the vendor repo's path words. Exit 3: neither.
spl_mesh_os() {
  local f="${1:-/etc/os-release}" id like code
  [[ -r "$f" ]] || return 3
  id="$(spl_mesh_osr "$f" ID)"; like="$(spl_mesh_osr "$f" ID_LIKE)"
  code="$(spl_mesh_osr "$f" VERSION_CODENAME)"; [[ -n "$code" ]] || code="$(spl_mesh_osr "$f" UBUNTU_CODENAME)"
  [[ "$code" =~ ^[a-z]+$ ]] || return 3
  case "$id" in debian|ubuntu) echo "$id $code"; return 0 ;; esac
  case " $like " in *" ubuntu "*) echo "ubuntu $code" ;; *" debian "*) echo "debian $code" ;; *) return 3 ;; esac
}

# spl_mesh_osr <os-release file> <key>: one value, its quotes dropped (read,
# never sourced).
spl_mesh_osr() {
  sed -n "s/^$2=//p" "$1" | sed -n '1{s/^"//;s/"$//;p}'
}

# spl_mesh_status_get <status json file> <what>: one fact of `tailscale status
# --json`: state (BackendState), url (AuthURL), ip (the own IPv4), expiry
# (Self.KeyExpiry), tags (Self.Tags, space separated), or peer:<name|ip> (that
# peer's IPv4, matched on its host name, DNS name or an address).
spl_mesh_status_get() {
  python3 - "$1" "$2" <<'PY'
import json, sys
try:
    s = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
w, me = sys.argv[2], s.get("Self") or {}
v4 = lambda n: next((a for a in (n.get("TailscaleIPs") or []) if ":" not in a), "")
if w == "state": print(s.get("BackendState") or "")
elif w == "url": print(s.get("AuthURL") or "")
elif w == "ip": print(v4(me))
elif w == "expiry": print(me.get("KeyExpiry") or "")
elif w == "tags": print(" ".join(me.get("Tags") or []))
elif w.startswith("peer:"):
    q = w[5:].lower()
    for p in (s.get("Peer") or {}).values():
        dns = (p.get("DNSName") or "").lower().rstrip(".")
        names = {(p.get("HostName") or "").lower(), dns, dns.split(".")[0]} | set(p.get("TailscaleIPs") or [])
        if q in names:
            print(v4(p)); break
PY
}
