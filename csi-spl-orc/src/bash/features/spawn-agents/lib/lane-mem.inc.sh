# shellcheck shell=bash
# lane-mem.inc.sh: the memory limit of one lane (SPL-8044, spec 071 section
# 11). Sourced by spawn-core.inc.sh and restore-core.inc.sh, not executed.
#
# Why: lanes ran with no memory limit; on 2026-12-14 one box froze for 10
# hours (journald wedged, nobody paged). One runaway lane, or many heavy test
# gates at once, can take a box's last memory. Now each lane (its CLI and
# every child it starts, its test runs too) runs in its own systemd scope
# under the agent user's manager, inside one parent slice for all lanes, so
# the lanes together leave headroom for sshd and journald.
#
#   spool_lane_mem_prefix ID
#       the words the launch line puts after its `exec`:
#       bash '<scripts>/lane-mem-scope.sh' '<ID>' '<high>' '<max>' '<swap>' '<fleet>' --
#       nothing when the limit is off; exit 2, the reason on stderr, for a
#       value that is not a memory size.
#
# The values, first one set wins, each on its own:
#   env       SPOOL_LANE_MEM_HIGH, _MAX, _SWAP_MAX, _FLEET_MAX (a test, a hand run)
#   box.env   the same names in <spool root>/box.env (SPOOL_BOX_ENV): a box
#             id is estate data, so a box never has to be named in the repo
#   cnf       env.box.lane_mem.by_box.<box>.<key>, then env.box.lane_mem.<key>
#             (keys memory_high, memory_max, swap_max, fleet_max), of
#             SPOOL_LANE_MEM_CNF, else this checkout's all.env.yaml
# SPOOL_LANE_MEM=off (env or box.env), or cnf enabled: false, turns it off;
# SPOOL_LANE_MEM=on beats a cnf enabled: false. A value is a systemd memory
# size: <n>K|M|G|T (n from 1, the unit required: systemd reads a bare
# number as bytes), <n>% of the box's RAM (1-100) or infinity. No value
# found (no cnf, no yq): no limit, with a WARN.
# Test: tests/test-lane-mem.sh

SPOOL_LANE_MEM_RX='^([1-9][0-9]*[KMGT]|([1-9][0-9]?|100)%|infinity)$'

# _lane_mem_boxenv KEY: KEY's value in box.env, builtins only.
_lane_mem_boxenv() {
  local f="${SPOOL_BOX_ENV:-${SPOOL_ROOT:-/var/spool-hub}/box.env}" k v
  [ -r "$f" ] || return 1
  while IFS='=' read -r k v || [ -n "$k" ]; do
    k="${k#export }"
    [ "$k" = "$1" ] || continue
    v="${v%$'\r'}"; v="${v#\"}"; v="${v%\"}"; v="${v#\'}"; v="${v%\'}"
    printf '%s' "$v"; return 0
  done <"$f"
  return 1
}

_lane_mem_box() {
  local f
  f="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../../../lib/bash/funcs/spl-desk-box.func.sh"
  # shellcheck source=/dev/null
  declare -F spl_box_name >/dev/null || { [ -r "$f" ] && . "$f"; }
  if declare -F spl_box_name >/dev/null; then spl_box_name; else hostname -s 2>/dev/null; fi
}

# _lane_mem_cnf: enabled, high, max, swap, fleet from the cnf, one per line
# (empty = not set; enabled is printed as is, `//` would turn a false into
# the default); nothing, with a WARN, when the cnf is not read.
_lane_mem_cnf() {
  local cnf="${SPOOL_LANE_MEM_CNF:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../../../../csi-spl-cnf/csi-spl/all.env.yaml}"
  [ -r "$cnf" ] || { echo "spool-env: WARN lane memory: no cnf at ${cnf}" >&2; return 0; }
  command -v yq >/dev/null 2>&1 || { echo "spool-env: WARN lane memory: no yq, cnf env.box.lane_mem not read" >&2; return 0; }
  # shellcheck disable=SC2016 # yq's own $m and $b
  BOX="$(_lane_mem_box)" yq -r '(.env.box.lane_mem // {}) as $m | (($m.by_box // {})[strenv(BOX)] // {}) as $b
    | [($m.enabled | tostring), ($b.memory_high // $m.memory_high // ""), ($b.memory_max // $m.memory_max // ""),
       ($b.swap_max // $m.swap_max // ""), ($b.fleet_max // $m.fleet_max // "")] | .[] | tostring' "$cnf" 2>/dev/null
}

spool_lane_mem_prefix() {  # ID
  local id="$1" on k v i=1 name
  local -a cell=() val=()
  on="${SPOOL_LANE_MEM:-$(_lane_mem_boxenv SPOOL_LANE_MEM)}"
  [ "$on" = off ] && return 0
  mapfile -t cell < <(_lane_mem_cnf)
  [ "${cell[0]:-true}" = false ] && [ "$on" != on ] && return 0
  for k in HIGH MAX SWAP_MAX FLEET_MAX; do
    name="SPOOL_LANE_MEM_${k}"
    v="${!name:-}"
    [ -n "$v" ] || v="$(_lane_mem_boxenv "$name")" || v=""
    [ -n "$v" ] || v="${cell[i]:-}"
    if [ -z "$v" ]; then
      echo "spool-env: WARN lane memory: no ${name} (env, box.env or cnf env.box.lane_mem): ${id} runs with no memory limit" >&2
      return 0
    fi
    [[ "$v" =~ $SPOOL_LANE_MEM_RX ]] || {
      echo "spool-env: REFUSED lane memory ${name}='${v}': want <n>K|M|G|T (n from 1), <n>% (1-100) or infinity (SPL-8044)" >&2; return 2; }
    val+=("$v"); i=$((i + 1))
  done
  printf "bash '%s/lane-mem-scope.sh' '%s' '%s' '%s' '%s' '%s' --" \
    "$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../scripts" && pwd)" "$id" "${val[@]}"
}
