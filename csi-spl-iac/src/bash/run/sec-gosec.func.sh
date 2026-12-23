#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Go SAST (gosec) on the hub module, gate on HIGH severity against a
# @description count-per-(rule,file) baseline (.gosec-baseline.txt). Runs a
# @description negative control first: a planted G404 (weak-rand) module gosec
# @description MUST flag. A tool that reports nothing on it proves nothing and
# @description the action fails closed. Then it scans the hub and fails on any
# @description HIGH finding that exceeds the baseline (a NEW rule, file, or extra
# @description occurrence). Every gosec rule stays active. A missing tool fails
# @description closed; it is never a skip.
# @param SEC_GOSEC_ROOT (optional) - repo root; default the parent of APP_PATH
# @param SEC_GOSEC_BIN (optional) - override the tool, used by the hermetic test
# @param SEC_GOSEC_BASELINE (optional) - baseline file; default <root>/.gosec-baseline.txt
# @param SEC_GOSEC_WRITE_BASELINE (optional) - 1 to rewrite the baseline counts
# @param SEC_GOSEC_GO_FALLBACK (optional) - dir holding go when go is not on PATH;
# @param   default /usr/local/go/bin (sudo's secure_path drops it)
# @param SEC_GOSEC_PKGS (optional) - the packages to scan, relative to the module,
# @param   separated by spaces or newlines (e.g. ./internal/wire); default ./...
# @param   (the weekly scan, CI wf 62). Given a list, the gate compares only the
# @param   baseline lines of the files in those packages (the pre-push part).
# @param SEC_GOSEC_CONTROL_CACHE (optional) - file of the gosec binaries whose control
# @param   passed (sha256 of the binary + go version), default
# @param   ~/.cache/csi-spl/gosec-control.ok; '-' = run the control every time.
# @param   A listed binary skips the control: same binary, same verdict (SPL-9085)
# @example ./run -a do_sec_gosec
# @example SEC_GOSEC_PKGS='./internal/store ./internal/hub' ./run -a do_sec_gosec
#------------------------------------------------------------------------------

_SEC_GOSEC_VER=2.22.4

# shellcheck source=../../../lib/bash/funcs/sec-baseline.func.sh
declare -F _sec_baseline_gate >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/sec-baseline.func.sh"

_sec_gosec_root() {
  if [[ -n "${SEC_GOSEC_ROOT:-}" ]]; then printf '%s\n' "$SEC_GOSEC_ROOT"; return 0; fi
  local base="${APP_PATH:-}"
  if [[ -n "$base" && -f "$base/../csi-spl-api/src/go/spool-hub-api/go.mod" ]]; then (cd "$base/.." && pwd); return 0; fi
  if [[ -n "$base" && -f "$base/csi-spl-api/src/go/spool-hub-api/go.mod" ]]; then printf '%s\n' "$base"; return 0; fi
  do_log "FATAL SEC_GOSEC_ROOT is unset and APP_PATH is not the csi-spl tree"
  return 1
}

_sec_gosec_need() {
  command -v "$1" >/dev/null 2>&1 && return 0
  do_log "FATAL $1 is not on PATH -- the scan proved nothing"
  return 1
}

# gosec loads packages through the go toolchain: without go on PATH it reports
# nothing (control issues=-1). Put go on PATH from the fallback dir, or refuse.
_sec_gosec_go() {
  command -v go >/dev/null 2>&1 && return 0
  local fb="${SEC_GOSEC_GO_FALLBACK:-/usr/local/go/bin}"
  if [[ -x "$fb/go" ]]; then
    export PATH="$fb:$PATH"
    do_log "INFO go is not on PATH -- using $fb/go"
    return 0
  fi
  do_log "FATAL go is not on PATH and not at $fb/go -- gosec cannot load packages; install go or set SEC_GOSEC_GO_FALLBACK"
  return 1
}

# A bare gosec name that is not on PATH resolves to $(go env GOPATH)/bin, where
# 'go install' puts it. Prints the command to run.
_sec_gosec_bin() {
  local bin="$1" gp
  if [[ "$bin" != */* ]] && ! command -v "$bin" >/dev/null 2>&1; then
    gp=$(go env GOPATH 2>/dev/null) || gp=""
    [[ -n "$gp" && -x "$gp/bin/$bin" ]] && bin="$gp/bin/$bin"
  fi
  printf '%s\n' "$bin"
}

# A minimal buildable module gosec flags with G404 (weak rng), HIGH severity.
_sec_gosec_control_dir() {
  local d
  d=$(mktemp -d) || return 1
  cat >"$d/go.mod" <<'EOF'
module example.com/gosec-control

go 1.21
EOF
  cat >"$d/main.go" <<'EOF'
package main

import "math/rand"

func main() {
	token := rand.Intn(1000000)
	_ = token
}
EOF
  printf '%s\n' "$d"
}

# The control's verdict, cached per installed gosec binary (SPL-9085): every
# pre-push run used to compile the control module again. The id is the
# binary's sha256 plus the go version, so a new gosec (or go) runs it again.
_sec_gosec_control_cache() { printf '%s' "${SEC_GOSEC_CONTROL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/gosec-control.ok}"; }
_sec_gosec_control_id() {  # <bin> -> the id, or nothing when the binary cannot be read
  local p sum
  p=$(command -v "$1" 2>/dev/null) || return 0
  sum=$(sha256sum "$p" 2>/dev/null | cut -d' ' -f1) || return 0
  [[ -n "$sum" ]] && printf 'gosec-sha256=%s go=%s\n' "$sum" "$(go env GOVERSION 2>/dev/null || echo -)"
}

# The baseline rows whose file sits in one of <pkgs> (module-relative dirs such
# as ./internal/wire or .): gosec scans a package, not its subpackages.
_sec_gosec_baseline_of() {  # <baseline> <pkgs...>
  python3 - "$@" <<'PY'
import os, sys
pk = {os.path.normpath(p) for p in sys.argv[2:]}
for line in open(sys.argv[1]):
    row = line.split("#", 1)[0].strip()
    if row and os.path.normpath(os.path.dirname(row.split("|")[1]) or ".") in pk:
        print(line, end="")
PY
}

# The negative control: rc 1 when gosec reports nothing on the G404 module.
_sec_gosec_control() {  # <bin>
  local ctl n
  ctl=$(_sec_gosec_control_dir) || return 1
  do_log "INFO gosec $_SEC_GOSEC_VER control (want a G404 finding)"
  SEC_GOSEC_PHASE=control "$1" -fmt=json -quiet -severity high "$ctl/..." >"$ctl/out.json" 2>/dev/null
  n=$(python3 -c 'import json,sys
try: print(len(json.load(open(sys.argv[1])).get("Issues",[])))
except Exception: print(-1)' "$ctl/out.json" 2>/dev/null)
  rm -rf "$ctl"
  if [[ "$n" -lt 1 ]]; then
    do_log "FATAL control: gosec reported no finding on a planted G404 module (issues=$n) -- the check proved nothing"
    return 1
  fi
}

do_sec_gosec() {
  _sec_gosec_go || return 1
  local bin
  bin=$(_sec_gosec_bin "${SEC_GOSEC_BIN:-gosec}")
  _sec_gosec_need "$bin" || return 1
  local root mod baseline rc
  root=$(_sec_gosec_root) || return 1
  mod="$root/csi-spl-api/src/go/spool-hub-api"
  [[ -f "$mod/go.mod" ]] || { do_log "FATAL no go.mod at $mod"; return 1; }
  baseline="${SEC_GOSEC_BASELINE:-$root/.gosec-baseline.txt}"
  [[ -f "$baseline" ]] || { do_log "FATAL no $baseline -- gosec without a baseline is not this gate"; return 1; }

  # --- control: gosec must report a finding on a planted G404 module ---------
  local cc cid
  cc=$(_sec_gosec_control_cache); cid=$(_sec_gosec_control_id "$bin")
  if [[ "$cc" != - && -n "$cid" ]] && grep -qxF "$cid" "$cc" 2>/dev/null; then
    do_log "INFO gosec control: passed before for this binary ($cid, $cc) -- not run again"
  else
    _sec_gosec_control "$bin" || return 1
    [[ "$cc" == - || -z "$cid" ]] || { mkdir -p "$(dirname "$cc")" 2>/dev/null && printf '%s\n' "$cid" >>"$cc"; } 2>/dev/null || true
  fi

  # --- scan: gosec on the hub (or SEC_GOSEC_PKGS), HIGH severity, JSON -------
  local out grc=0 bl="$baseline"; out=$(mktemp)
  local -a scan=(); read -r -d '' -a scan <<<"${SEC_GOSEC_PKGS:-./...}" || true
  [[ "${#scan[@]}" -gt 0 ]] || scan=(./...)
  do_log "INFO gosec -severity high on $mod: ${scan[*]}"
  ( cd "$mod" && SEC_GOSEC_PHASE=scan "$bin" -fmt=json -quiet -severity high "${scan[@]}" ) >"$out" 2>/dev/null || grc=$?
  # -quiet prints nothing on a clean scan (exit 0): that reads as 0 findings.
  [[ "$grc" -eq 0 && ! -s "$out" ]] && printf '{"Issues":[]}\n' >"$out"
  if ! python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$out" 2>/dev/null; then
    do_log "FATAL gosec produced no parseable JSON -- the scan proved nothing (tool/build error)"
    rm -f "$out"
    return 1
  fi

  local counts; counts=$(mktemp)
  python3 - "$out" >"$counts" <<'PY'
import json,sys,collections
cur=collections.Counter()
for i in json.load(open(sys.argv[1])).get("Issues",[]):
    cur[(i["rule_id"],i["file"].split("spool-hub-api/")[-1])]+=1
for (rule,rel),n in sorted(cur.items()): print(f"{rule}|{rel}|{n}")
PY
  rm -f "$out"
  rc=0
  if [[ " ${scan[*]} " != *" ./... "* ]]; then
    [[ "${SEC_GOSEC_WRITE_BASELINE:-0}" == 1 ]] && { do_log "FATAL SEC_GOSEC_WRITE_BASELINE=1 needs the whole module: unset SEC_GOSEC_PKGS"; rm -f "$counts"; return 1; }
    bl=$(mktemp); _sec_gosec_baseline_of "$baseline" "${scan[@]}" >"$bl"
  fi
  if [[ "${SEC_GOSEC_WRITE_BASELINE:-0}" == 1 ]]; then
    _sec_baseline_write "$counts" "$baseline" || rc=1
  else
    _sec_baseline_gate "gosec high-severity" "$counts" "$bl" || rc=1
  fi
  rm -f "$counts"
  [[ "$bl" == "$baseline" ]] || rm -f "$bl"
  return "$rc"
}
