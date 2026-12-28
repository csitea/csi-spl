#!/bin/bash
#------------------------------------------------------------------------------
# @description Time a web UI build in the lab before it is released (spec 066
# @description section 14.4, SPL-9763): load_messages on a first and a repeat
# @description visit, switch_view, send_ack and type_next_paint, on a phone
# @description profile (CPU 4x, slow 4G) in one headless Chrome, base and head
# @description interleaved on this machine. The base runs twice in each round:
# @description what it differs from itself by is the noise, and a difference
# @description inside the noise is not called one. Information, never a gate:
# @description exit 0 also when head is slower. It touches no hub: the mock
# @description answers in the page, so a slower API is not in these numbers.
# @param LAB_BASE (required) - the .output/public of a mock build of the release before
# @param LAB_HEAD (required) - the .output/public of a mock build of the change
# @param LAB_N (optional) - rounds, 5..40, default 10 (about a minute each)
# @param LAB_MUST_SEE (optional) - the change in per cent it must be able to see, default 10
# @param LAB_OUT (optional) - keep the samples in this JSON file
# @param CHROME_PATH (optional) - default /usr/bin/google-chrome
# @example LAB_BASE=/tmp/base/public LAB_HEAD=../csi-spl-wui/.output/public ./run -a do_spl_wui_wait_lab
#------------------------------------------------------------------------------
do_spl_wui_wait_lab() {
  do_require_bin node python3 || return 1
  local n="${LAB_N:-10}" must="${LAB_MUST_SEE:-10}" chrome="${CHROME_PATH:-/usr/bin/google-chrome}" d base head out rc=0
  [[ "$n" =~ ^[0-9]{1,2}$ ]] && ((10#$n >= 5 && 10#$n <= 40)) || { do_log "FATAL LAB_N must be 5..40, got: '$n'"; return 1; }
  [[ "$must" =~ ^[0-9]{1,2}$ ]] && ((10#$must > 0)) || { do_log "FATAL LAB_MUST_SEE must be 1..99, got: '$must'"; return 1; }
  for d in "${LAB_BASE:-}" "${LAB_HEAD:-}"; do
    [[ -n "$d" && -f "$d/200.html" ]] || { do_log "FATAL LAB_BASE and LAB_HEAD must each be a generated bundle (no 200.html in '$d')"; return 1; }
  done
  [[ -x "$chrome" ]] || { do_log "FATAL no Chrome at $chrome (set CHROME_PATH)"; return 1; }
  base="$(cd "$LAB_BASE" && pwd)" && head="$(cd "$LAB_HEAD" && pwd)" && out="$(mktemp)" || return 1
  do_log "INFO wait lab: $n rounds of base, base again and head; load $(cut -d' ' -f1 /proc/loadavg) on $(nproc) CPUs" >&2
  ( cd "${PROJ_PATH%-orc}-wui" &&
    BASE_DIST="$base" HEAD_DIST="$head" OUT="$out" N="$((10#$n))" CHROME_PATH="$chrome" node tests/e2e/perf-wait-lab.timing.mjs ) >&2 &&
    python3 "$PROJ_PATH/src/bash/scripts/wui-wait.py" lab --input "$out" --must-see "$((10#$must))" || rc=1
  [[ "$rc" != 0 || -z "${LAB_OUT:-}" ]] || cp "$out" "$LAB_OUT" || rc=1
  rm -f "$out"
  [[ "$rc" == 0 ]] || do_log "FATAL the wait lab did not finish"
  return "$rc"
}
