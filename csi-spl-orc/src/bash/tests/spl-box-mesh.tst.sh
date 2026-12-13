#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the box mesh actions (SPL-7797, spec 058 third-box-tunnel-plan.md
#          section 5.1): do_spl_box_mesh_policy (A3), do_spl_box_mesh_join
#          (A1) and do_spl_box_mesh_check (A2). Hermetic: tailscale, ip,
#          docker and the root runner are stubs; no network, no root.
#   P1 the policy from the real cnf: exactly one rule, src tag:spl-box,
#      dst tag:spl-login-src:22; both tags owned by the admins
#   P2 a bad tag in the cnf -> exit 2, nothing printed on stdout
#   J1 the exact `up` words: the tag, --reset, no routes taken or offered, no
#      mesh DNS, the box tag as its name; never --advertise-routes,
#      --accept-routes=true, --ssh, --exit-node, an auth key
#   J2 a dry run touches nothing (no stub called) and prints that up line
#   J3 bad role / bad command / a bad name -> 2; not Debian or Ubuntu -> 3
#   J4 DRY_RUN=0, no client yet: the repo lines, then the recorded package
#      install (do_box_pkg_install), then tailscaled, then up
#   J5 up prints the approval URL and times out -> exit 4, the URL named
#   J6 up exits 0 -> exit 0; already Running with the tag -> no up at all
#   J7 no auth key on a command line or in the log, in every run above
#   J8 leave: the dry plan; DRY_RUN=0 logs out, purges, drops the repo
#   C1 the path works (role src) -> 0, and the check only read (no up,
#      logout or root call)
#   C2 not installed 3; not up 4 (the URL named); peer not on the mesh 5;
#      the peer routed through a docker bridge 6; the clash (192.168.0.0/20
#      on the mesh device) 7; a docker network inside 100.64.0.0/10 8
#   C3 role box: the peer from LAPTOP_MOVE_SSH, the probe ok -> 0; the
#      probe fails -> 9
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-box-mesh-join spl-box-mesh-check spl-box-mesh-policy"

CO="$T/co"; mkdir -p "$CO/csi-spl-cnf/csi-spl" "$T/stub" "$T/ts"
mesh_cnf() {
  printf '{"env":{"box":{"mesh":{"tag_src":"%s","tag_box":"tag:spl-box","port":22,"dev":"tailscale0","cidr":"100.64.0.0/10","apt_repo":"https://repo.example.com/stable","up_timeout":"300s"}},"steps":{"060-gcp-vm-satellite":{"box_agent_user":"agt-u"}}}}\n' \
    "${1:-tag:spl-login-src}" >"$CO/csi-spl-cnf/csi-spl/prd.env.json"
}
mesh_cnf
printf 'ID=debian\nVERSION_CODENAME=bookworm\n' >"$T/os-debian"
printf 'ID=fedora\nVERSION_CODENAME=forty\n' >"$T/os-fedora"
printf 'ID=linuxmint\nID_LIKE="ubuntu debian"\nVERSION_CODENAME=wilma\n' >"$T/os-mint"
cat >"$T/ts/tailscale" <<'EOF'
#!/bin/sh
echo "tailscale $*" >>"$STUB_LOG"
case "$1" in
  status) cat "$TS_STATUS" 2>/dev/null ;;
  up) cat "$TS_UP_OUT" 2>/dev/null; exit "${TS_UP_RC:-0}" ;;
esac
exit 0
EOF
cat >"$T/stub/ip" <<'EOF'
#!/bin/sh
echo "ip $*" >>"$STUB_LOG"
case "$1 $2" in "route get") cat "$IP_GET" ;; "route show") cat "$IP_SHOW" ;; esac
EOF
cat >"$T/stub/docker" <<'EOF'
#!/bin/sh
echo "docker $*" >>"$STUB_LOG"
case "$1 $2" in "network ls") echo n1 ;; "network inspect") echo "${DOCKER_NETS:-172.17.0.0/16 }" ;; esac
EOF
cat >"$T/rootrun" <<'EOF'
#!/usr/bin/env bash
for c in "$@"; do echo "ROOT $c" >>"$STUB_LOG"; done
EOF
chmod +x "$T/ts/tailscale" "$T/stub/ip" "$T/stub/docker" "$T/rootrun"
st_json() { # <state> [tags] [url]
  printf '{"BackendState":"%s","AuthURL":"%s","Self":{"HostName":"lap-x","TailscaleIPs":["100.101.1.2","fd7a::2"],"Tags":[%s],"KeyExpiry":"2027-06-01T00:00:00Z"},"Peer":{"k1":{"HostName":"home-x","DNSName":"home-x.tail1.ts.net.","TailscaleIPs":["100.101.9.9"]}}}\n' \
    "$1" "${3:-}" "${2:-}" >"$T/st.json"
}
# NOTS_PATH: $PATH with a box's real client hidden (a dir holding tailscale is
# mirrored without it), so WITH_TS=0 holds on a box already on the mesh
NOTS_PATH=""; IFS=: read -ra pdirs <<<"$PATH"
for d in "${pdirs[@]}"; do
  if [[ -e "$d/tailscale" ]]; then
    m="$T/nots/$(( ${#NOTS_PATH} ))"; mkdir -p "$m"
    for f in "$d"/*; do [[ "${f##*/}" == tailscale ]] || ln -s "$f" "$m/${f##*/}"; done; d="$m"
  fi
  NOTS_PATH+="${NOTS_PATH:+:}$d"
done
mesh() { # <SNIPPET> [VAR=v]... ; WITH_TS=0 hides the client; a caller's AGENT_ID is cleared
  local sn="$1"; shift
  : >"$T/calls.log"
  local p="$T/stub:$PATH"; [[ "${WITH_TS:-1}" == 1 ]] && p="$T/ts:$p" || p="$T/stub:$NOTS_PATH"
  SNIPPET="$sn" in_orc PATH="$p" MESH_CHECKOUT="$CO" MESH_ENV=prd MESH_OS_RELEASE="$T/os-debian" MESH_HOSTNAME=lap-x \
    AGENT_ID= MESH_ROOT_RUN="$T/rootrun" MESH_NO_SUDO=1 TS_STATUS="$T/st.json" TS_UP_OUT="$T/up.out" IP_GET="$T/rget" IP_SHOW="$T/rshow" "$@" >"$T/o" 2>&1
}

# P1 -- the real cnf of this checkout
SNIPPET=do_spl_box_mesh_policy in_orc MESH_CHECKOUT="$APP_ROOT" MESH_ENV=prd >"$T/pol" 2>&1
p1="$(python3 -c '
import json,sys; d=json.load(open(sys.argv[1])); a=d["acls"]
print(len(a), a[0]["action"], a[0]["src"], a[0]["dst"], sorted(d["tagOwners"]), d["tagOwners"]["tag:spl-box"])' "$T/pol" 2>&1)"
[[ "$p1" == "1 accept ['tag:spl-box'] ['tag:spl-login-src:22'] ['tag:spl-box', 'tag:spl-login-src'] ['autogroup:admin']" ]] \
  && pass "P1 one rule: tag:spl-box -> tag:spl-login-src:22 (real cnf)" || fail "P1 policy: $p1 / $(cat "$T/pol")"
# P2
mesh_cnf 'tag:BAD TAG'
SNIPPET=do_spl_box_mesh_policy in_orc MESH_CHECKOUT="$CO" MESH_ENV=prd >"$T/pol" 2>/dev/null; rc=$?
[[ $rc -eq 2 ]] && ! grep -q acls "$T/pol" && pass "P2 a bad tag -> 2, no policy" || fail "P2 rc=$rc"
mesh_cnf

# J1
w="$(bash -c 'source "$1"; spl_mesh_up_args tag:spl-box lap-x 300s | tr "\n" " "' _ "$PROJ_ROOT/lib/bash/funcs/spl-box-mesh.func.sh")"
[[ "$w" == "up --reset --advertise-tags=tag:spl-box --accept-routes=false --accept-dns=false --hostname=lap-x --timeout=300s " ]] \
  && pass "J1 the exact up words" || fail "J1 up words: $w"
[[ ! "$w" =~ advertise-routes|accept-routes=true|--ssh|exit-node|auth-?key ]] && pass "J1 no routes, ssh, exit node or auth key" || fail "J1 a forbidden flag: $w"
# J2
mesh do_spl_box_mesh_join MESH_ROLE=box; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q 'tailscale up --reset --advertise-tags=tag:spl-box --accept-routes=false --accept-dns=false --hostname=lap-x --timeout=300s' "$T/o" \
  && grep -q "repo.example.com/stable/debian/bookworm.noarmor.gpg" "$T/o" && pass "J2 dry run: the plan, nothing called" || fail "J2 rc=$rc calls=$(cat "$T/calls.log") $(cat "$T/o")"
cp "$T/o" "$T/all.o"
# J3
bad=""
mesh do_spl_box_mesh_join MESH_ROLE=other; [[ $? -eq 2 ]] || bad+=" role"
mesh do_spl_box_mesh_join MESH_ROLE=box MESH_CMD=nuke; [[ $? -eq 2 ]] || bad+=" cmd"
mesh do_spl_box_mesh_join MESH_ROLE=box MESH_HOSTNAME='Bad Name'; [[ $? -eq 2 ]] || bad+=" name"
mesh do_spl_box_mesh_join MESH_ROLE=box MESH_OS_RELEASE="$T/os-fedora"; [[ $? -eq 3 ]] || bad+=" fedora"
mesh do_spl_box_mesh_join MESH_ROLE=box MESH_OS_RELEASE="$T/os-mint"; [[ $? -eq 0 ]] && grep -q 'ubuntu/wilma' "$T/o" || bad+=" mint"
[[ -z "$bad" ]] && pass "J3 usage 2, not Debian/Ubuntu 3, an Ubuntu derivative takes the ubuntu repo" || fail "J3:$bad"
# J4
WITH_TS=0 mesh do_spl_box_mesh_join MESH_ROLE=src DRY_RUN=0; rc=$?
cat "$T/o" >>"$T/all.o"
order="$(sed -nE 's/^ROOT install -d -m 0755 \/usr\/share\/keyrings.*/key/p; s/^ROOT curl -fsSL .*tailscale\.list.*/list/p; s/^ROOT cd .*do_box_pkg_install$/pkg/p; s/^ROOT systemctl enable --now tailscaled$/svc/p' "$T/calls.log" | tr '\n' '|')"
grep -q "BOX_PKG=tailscale BOX_PKG_REASON='the fleet mesh (SPL-7797)' AGENT_ID='mesh-lap-x' DRY_RUN=0 ./run -a do_box_pkg_install" "$T/calls.log" \
  && [[ "$order" == "key|list|pkg|svc|" ]] \
  && pass "J4 no client: repo, recorded package, tailscaled, in order" || fail "J4 rc=$rc order=$order $(cat "$T/calls.log")"
# J5
st_json NeedsLogin; printf 'To authenticate, visit:\n\n\thttps://login.example.com/a/abc123\n\ntimeout waiting for login\n' >"$T/up.out"
mesh do_spl_box_mesh_join MESH_ROLE=box DRY_RUN=0 TS_UP_RC=1; rc=$?
cat "$T/o" >>"$T/all.o"
[[ $rc -eq 4 ]] && grep -q 'WAIT .*send him https://login.example.com/a/abc123' "$T/o" && grep -q 'ROOT systemctl enable --now tailscaled' "$T/calls.log" \
  && grep -q 'tailscale up --reset --advertise-tags=tag:spl-box' "$T/calls.log" && pass "J5 not approved yet -> 4, the URL named" || fail "J5 rc=$rc $(cat "$T/o")"
# J6
: >"$T/up.out"
mesh do_spl_box_mesh_join MESH_ROLE=box DRY_RUN=0 TS_UP_RC=0; rc=$?
[[ $rc -eq 0 ]] && grep -q 'OK on the mesh as tag:spl-box' "$T/o" && pass "J6 up 0 -> 0" || fail "J6 rc=$rc $(cat "$T/o")"
st_json Running '"tag:spl-box"'
mesh do_spl_box_mesh_join MESH_ROLE=box DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && grep -q 'already on the mesh as 100.101.1.2' "$T/o" && ! grep -qE 'tailscale up|ROOT' "$T/calls.log" \
  && pass "J6 already on the mesh: no up, no root call" || fail "J6 rejoin rc=$rc $(cat "$T/calls.log")"
# J7
! grep -qiE 'auth-?key|tskey' "$T/all.o" "$T/calls.log" && pass "J7 no auth key on any line or log" || fail "J7 an auth key word"
# J8
mesh do_spl_box_mesh_join MESH_CMD=leave; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls.log" ]] && grep -q 'apt-get purge -y tailscale' "$T/o" && pass "J8 leave dry run: the plan only" || fail "J8 dry rc=$rc"
mesh do_spl_box_mesh_join MESH_CMD=leave DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && grep -q 'ROOT tailscale logout' "$T/calls.log" && grep -q 'ROOT .*apt-get purge -y tailscale' "$T/calls.log" \
  && grep -q 'ROOT rm -f /etc/apt/sources.list.d/tailscale.list' "$T/calls.log" && pass "J8 leave: logout, purge, repo dropped" || fail "J8 rc=$rc"

# C1
st_json Running '"tag:spl-login-src"'
echo "100.101.9.9 dev tailscale0 table 52 src 100.101.1.2 uid 0" >"$T/rget"
printf '100.101.9.9 table 52\nlocal 100.101.1.2 table local proto kernel scope host src 100.101.1.2\nfd7a:115c:a1e0::/48 table 52\n' >"$T/rshow"
mesh do_spl_box_mesh_check MESH_ROLE=src MESH_PEER=home-x; rc=$?
[[ $rc -eq 0 ]] && grep -q 'the peer home-x is 100.101.9.9; key expiry: 2027-06-01' "$T/o" \
  && ! grep -qE 'tailscale (up|logout)|ROOT' "$T/calls.log" && pass "C1 the path works, read-only" || fail "C1 rc=$rc $(cat "$T/o")"
# C2
c2() { local want="$1"; shift; mesh do_spl_box_mesh_check MESH_ROLE=src MESH_PEER=home-x "$@"; local r=$?; [[ $r -eq $want ]] || bad+=" want$want-got$r($(tail -n1 "$T/o"))"; }
bad=""
WITH_TS=0 c2 3
st_json NeedsLogin '' https://login.example.com/a/zz; c2 4; grep -q 'approves https://login.example.com/a/zz' "$T/o" || bad+=" url"
st_json Running; mesh do_spl_box_mesh_check MESH_ROLE=src MESH_PEER=nobody; [[ $? -eq 5 ]] || bad+=" peer"
echo "100.101.9.9 dev docker0 src 192.168.0.1 uid 0" >"$T/rget"; c2 6
echo "100.101.9.9 dev tailscale0 table 52 src 100.101.1.2 uid 0" >"$T/rget"
printf '100.101.9.9 table 52\n192.168.0.0/20 table 52\n' >"$T/rshow"; c2 7; grep -q 'the clash: route 192.168.0.0/20 is on tailscale0' "$T/o" || bad+=" clash-line"
printf 'default table 52\n' >"$T/rshow"; c2 7
printf '100.101.9.9 table 52\n' >"$T/rshow"; c2 8 DOCKER_NETS="172.17.0.0/16 100.100.0.0/16 "
c2 0 DOCKER_NETS="172.17.0.0/16 192.168.0.0/20 "
[[ -z "$bad" ]] && pass "C2 exits 3 4 5 6 7 7 8, a docker 192.168.0.0/20 alone is no clash" || fail "C2:$bad"
# C3
printf 'LAPTOP_MOVE_SSH=agt-u@home-x\n' >"$T/lap.env"
mesh do_spl_box_mesh_check LAPTOP_ENV_FILE="$T/lap.env" MESH_PROBE_CMD='echo "probe $1" >>"$STUB_LOG"'; rc=$?
[[ $rc -eq 0 ]] && grep -q 'probe agt-u@home-x' "$T/calls.log" && pass "C3 role box: the peer from LAPTOP_MOVE_SSH, the probe ok -> 0" || fail "C3 rc=$rc $(cat "$T/o")"
mesh do_spl_box_mesh_check LAPTOP_ENV_FILE="$T/lap.env" MESH_PROBE_CMD='exit 255'; rc=$?
[[ $rc -eq 9 ]] && pass "C3 the probe fails -> 9" || fail "C3 probe rc=$rc"

echo "spl-box-mesh: $fails failure(s)"
exit $(( fails > 0 ))
