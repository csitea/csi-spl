# shellcheck shell=sh
# Sourced first by the package.json scripts (`. src/node/pick-node.sh && ...`),
# so that they run on a Node that package.json engines.node allows (SPL-10213):
#   1. the node on PATH fits: nothing changes;
#   2. else the first fitting `<dir>/node` goes first on PATH, from
#      WUI_NODE_DIRS (colon separated, like PATH), then the Nodes pnpm keeps
#      (PNPM_HOME or its Linux default), then do_box_toolchain_install's;
#   3. else one FATAL line, and the script does not start.
# Installs nothing. The dependencies are not rebuilt: after an install by
# another Node, a native module that fails to load needs a fresh install.

# _pn_fits <v1.2.3>: 0 when _pn_want (only `^a.b.c` and `>=a.b.c`, joined by
# `||`) allows it. A pre-release never fits.
_pn_fits() {
  printf '%s\n' "$1" | grep -Eqx 'v[0-9]+\.[0-9]+\.[0-9]+' || return 1
  printf '%s\n' "$_pn_want" | awk -v have="${1#v}" '{
    split(have, h, ".")
    n = split($0, alt, / *\|\| */)
    for (i = 1; i <= n; i++) {
      caret = (alt[i] ~ /^\^/); sub(/^(\^|>=)/, "", alt[i]); split(alt[i], w, ".")
      if (caret && h[1] + 0 != w[1] + 0) continue
      d = h[1] - w[1]; if (!d) d = h[2] - w[2]; if (!d) d = h[3] - w[3]
      if (d >= 0) ok = 1
    }
  } END { exit !ok }'
}

# _pn_try <dir>: put <dir> first on PATH when its node fits.
_pn_try() {
  [ -x "$1/node" ] || return 1
  _pn_got="$("$1/node" -v 2>/dev/null)" && _pn_fits "$_pn_got" || return 1
  PATH="$1:$PATH" NODE="$1/node" npm_node_execpath="$1/node"
  export PATH NODE npm_node_execpath
  echo "pick-node: Node $_pn_got from $1 (PATH has $_pn_have, csi-spl-wui wants $_pn_want)" >&2
}

_pn_search() {
  _pn_rest="${WUI_NODE_DIRS:-}:"
  while [ -n "$_pn_rest" ]; do
    _pn_dir="${_pn_rest%%:*}" _pn_rest="${_pn_rest#*:}"
    [ -n "$_pn_dir" ] && _pn_try "$_pn_dir" && return 0
  done
  for _pn_dir in "${PNPM_HOME:-${XDG_DATA_HOME:-${HOME:-}/.local/share}/pnpm}"/nodejs/*/bin \
    "${TOOLCHAIN_PREFIX:-/usr/local/lib/csi-spl-toolchain}"/node-*/bin; do
    _pn_try "$_pn_dir" && return 0
  done
  return 1
}

_pn_main() {
  _pn_want="$(sed -n '/"engines"/,/}/s/.*"node": *"\([^"]*\)".*/\1/p' package.json)"
  printf '%s\n' "$_pn_want" | grep -Eqx '(\^|>=)[0-9]+\.[0-9]+\.[0-9]+( *\|\| *(\^|>=)[0-9]+\.[0-9]+\.[0-9]+)*' || {
    echo "pick-node: FATAL cannot read engines.node '$_pn_want' of $PWD/package.json: only ^a.b.c and >=a.b.c joined by || are known" >&2
    return 1
  }
  _pn_have="$(node -v 2>/dev/null)" || _pn_have="no node"
  _pn_fits "$_pn_have" && return 0
  _pn_search && return 0
  echo "pick-node: FATAL csi-spl-wui wants Node $_pn_want, PATH has $_pn_have, and no listed Node fits (WUI_NODE_DIRS='${WUI_NODE_DIRS:-}'): install one and set WUI_NODE_DIRS=<the dir that holds its node>" >&2
  return 1
}

_pn_main
