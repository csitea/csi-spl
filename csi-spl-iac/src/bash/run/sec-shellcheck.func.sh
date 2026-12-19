#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Bash static analysis (shellcheck) for this repo's shell, gate on
# @description ERROR level. Runs a negative control first: a planted broken
# @description script shellcheck MUST flag. A tool that reports nothing on it
# @description proves nothing and the action fails closed. Then it scans every
# @description *.sh under the iac + orc + cnf + api + wui trees at severity error.
# @description A missing tool fails closed; it is never a skip. Then the
# @description warning level is held to .shellcheck-warning-baseline.txt.
# @param SEC_SHELLCHECK_ROOT (optional) - repo root; default the parent of APP_PATH
# @param SEC_SHELLCHECK_BIN (optional) - override the tool, used by the hermetic test
# @param SEC_SHELLCHECK_SEVERITY (optional) - default error
# @param SEC_SHELLCHECK_WARN_BASELINE (optional) - default <root>/.shellcheck-warning-baseline.txt
# @param SEC_SHELLCHECK_FILES (optional) - newline list of root-relative *.sh to scan
# @param        INSTEAD of the whole tree (the pre-push lint part: touched files only)
# @param SEC_SHELLCHECK_JOBS (optional) - parallel shellcheck processes; default nproc
# @param SEC_SHELLCHECK_TIMEOUT (optional) - seconds one batch (and one file) may run; default 120
# @param SEC_SHELLCHECK_MEM_KB (optional) - ulimit -v of one batch in kB, or unlimited; default 8388608 (8 GiB)
# @example ./run -a do_sec_shellcheck
#------------------------------------------------------------------------------

_SEC_SHELLCHECK_VER=0.10.0
# The caps of one batch (SPL-8519). Measured on 2827 files, 0.10.0, n=1 run:
# the slowest batch of 40 took 23 s, the largest file alone (a 325 KB test)
# 9.6 s and 3.2 GB RSS; it fails at ulimit -v 4 GiB and passes at 6 GiB.
_SEC_SHELLCHECK_TIMEOUT=120
_SEC_SHELLCHECK_MEM_KB=8388608
# The trees a whole-tree scan reads, relative to the repo root.
_SEC_SHELLCHECK_TREES="csi-spl-iac/src/bash csi-spl-iac/lib/bash csi-spl-orc/src/bash csi-spl-orc/lib/bash csi-spl-cnf/src/bash csi-spl-api/src csi-spl-wui/src"

# shellcheck source=../../../lib/bash/funcs/sec-baseline.func.sh disable=SC1091
declare -F _sec_baseline_gate >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/sec-baseline.func.sh"

_sec_shellcheck_root() {
  if [[ -n "${SEC_SHELLCHECK_ROOT:-}" ]]; then printf '%s\n' "$SEC_SHELLCHECK_ROOT"; return 0; fi
  local base="${APP_PATH:-}"
  if [[ -n "$base" && -f "$base/../csi-spl-api/src/go/spool-hub-api/go.mod" ]]; then (cd "$base/.." && pwd); return 0; fi
  if [[ -n "$base" && -f "$base/csi-spl-api/src/go/spool-hub-api/go.mod" ]]; then printf '%s\n' "$base"; return 0; fi
  do_log "FATAL SEC_SHELLCHECK_ROOT is unset and APP_PATH is not the csi-spl tree"
  return 1
}

_sec_shellcheck_need() {
  command -v "$1" >/dev/null 2>&1 && return 0
  do_log "FATAL $1 is not on PATH -- the scan proved nothing"
  return 1
}

# A script shellcheck flags at error level regardless of version: `-f` with a
# glob (SC2144). Directory removed by the caller.
_sec_shellcheck_control_dir() {
  local d
  d=$(mktemp -d) || return 1
  cat >"$d/bad.sh" <<'EOF'
#!/bin/bash
if [ -f *.log ]; then
  echo has-log
fi
EOF
  printf '%s\n' "$d"
}

do_sec_shellcheck() {
  local bin="${SEC_SHELLCHECK_BIN:-shellcheck}"
  _sec_shellcheck_need "$bin" || return 1
  local root sev ctl rc
  root=$(_sec_shellcheck_root) || return 1
  sev="${SEC_SHELLCHECK_SEVERITY:-error}"

  ctl=$(_sec_shellcheck_control_dir) || return 1
  do_log "INFO shellcheck $_SEC_SHELLCHECK_VER control (want a finding at -S $sev, non-zero)"
  rc=0
  SEC_SHELLCHECK_PHASE=control "$bin" -S "$sev" -f gcc "$ctl/bad.sh" >"$ctl/out" 2>&1 || rc=$?
  if [[ "$rc" -eq 0 ]] || ! grep -qE 'SC[0-9]{4}' "$ctl/out"; then
    do_log "FATAL control: shellcheck reported nothing on a broken script (exit $rc) -- the check proved nothing"
    sed 's/^/  /' "$ctl/out"
    rm -rf "$ctl"
    return 1
  fi
  rm -rf "$ctl"

  # Scope: the bash the owner named -- "every bash action" -- plus its libs and
  # tests under iac + orc + cnf, and every .sh of the hub (csi-spl-api/src:
  # build, tests, docker entrypoints) and the WUI (csi-spl-wui/src/docker), r6-04.
  local scan_dirs=() d
  for d in $_SEC_SHELLCHECK_TREES; do
    [[ -d "$root/$d" ]] && scan_dirs+=("$root/$d")
  done
  if [[ "${#scan_dirs[@]}" -eq 0 ]]; then
    do_log "FATAL no bash tree found under $root -- refusing a scan that checks nothing"
    return 1
  fi

  local files=() f
  if [[ -n "${SEC_SHELLCHECK_FILES:-}" ]]; then
    while IFS= read -r f; do [[ -n "$f" ]] && files+=("$root/$f"); done <<<"$SEC_SHELLCHECK_FILES"
  else
    while IFS= read -r f; do files+=("$f"); done < <(
      find "${scan_dirs[@]}" -type f -name '*.sh' 2>/dev/null | grep -v '/node_modules/' | sort
    )
  fi
  if [[ "${#files[@]}" -eq 0 ]]; then
    do_log "FATAL no *.sh found under the bash trees -- refusing a scan that checks nothing"
    return 1
  fi

  _sec_shellcheck_scan "$bin" "$root" "$sev" "${files[@]}"
}

# One parallel -S warning pass serves both gates when the gate is error
# level (perf round 4, C4): an error pass then a warning pass read the same
# ~690 files twice, serially (wf67 step median 110 s, n=12). Warning output
# holds every error line, so the error verdict is its `: error:` lines.
_sec_shellcheck_scan() {
  local bin="$1" root="$2" sev="$3" rc; shift 3
  local files=("$@")
  local log; log=$(mktemp)
  if [[ "$sev" == error ]]; then
    do_log "INFO shellcheck -S warning on ${#files[@]} script(s) (iac + orc + cnf + api + wui), error gate + warning ratchet"
    rc=0
    _sec_shellcheck_par "$bin" warning warn "$log" "${files[@]}" || rc=$?
    if [[ "$rc" -ne 0 ]] || grep -q ': error: ' "$log"; then
      do_log "FATAL shellcheck: error-level findings (or tool error, exit $rc)"
      if [[ "$rc" -ne 0 ]]; then sed 's/^/  /' "$log"; else grep ': error: ' "$log" | sed 's/^/  /'; fi
      rm -f "$log"
      return 1
    fi
    do_log "INFO shellcheck: no error-level findings"
    _sec_shellcheck_warn_ratchet "$root" "$log" "${files[@]}"
    rc=$?
    rm -f "$log"
    return "$rc"
  fi
  do_log "INFO shellcheck -S $sev on ${#files[@]} script(s) (iac + orc + cnf + api + wui)"
  rc=0
  _sec_shellcheck_par "$bin" "$sev" scan "$log" "${files[@]}" || rc=$?
  if [[ "$rc" -ne 0 ]] || [[ -s "$log" ]]; then
    do_log "FATAL shellcheck: $sev-level findings (or tool error, exit $rc)"
    sed 's/^/  /' "$log"
    rm -f "$log"
    return 1
  fi
  do_log "INFO shellcheck: no $sev-level findings"
  : >"$log"
  _sec_shellcheck_par "$bin" warning warn "$log" "${files[@]}" || {
    do_log "FATAL shellcheck warning pass: tool error"; sed 's/^/  /' "$log"; rm -f "$log"; return 1
  }
  _sec_shellcheck_warn_ratchet "$root" "$log" "${files[@]}"
  rc=$?
  rm -f "$log"
  return "$rc"
}

# _sec_shellcheck_par <bin> <severity> <phase> <log> <file>...
# Runs the tool over the files in batches of 40, SEC_SHELLCHECK_JOBS (default
# nproc) at a time. Each batch writes its own file, so lines never interleave;
# the log is their lines stably sorted by file name. Exit 1 (findings) is not
# an error here, the caller reads the lines; any other exit of any batch is a
# tool error: its output stays in the log and this returns 2.
# Every batch runs under a time and a memory cap (SPL-8519: a run that followed
# sources grew to 8.2 GB over 3 h and held a gate slot). A batch over a cap is
# re-run file by file under the same cap, so a batch slow only as a whole still
# passes; a file over its cap alone is named in a `cap:` line and returns 2.
_sec_shellcheck_par() {
  local bin="$1" sev="$2" phase="$3" log="$4" d; shift 4
  local jobs="${SEC_SHELLCHECK_JOBS:-$(nproc 2>/dev/null || echo 4)}"
  local to="${SEC_SHELLCHECK_TIMEOUT:-$_SEC_SHELLCHECK_TIMEOUT}" mem="${SEC_SHELLCHECK_MEM_KB:-$_SEC_SHELLCHECK_MEM_KB}"
  [[ "$to" =~ ^[1-9][0-9]*$ && "$mem" =~ ^([1-9][0-9]*|unlimited)$ ]] || {
    do_log "FATAL SEC_SHELLCHECK_TIMEOUT=$to / SEC_SHELLCHECK_MEM_KB=$mem: want whole seconds and kB (or unlimited)"; return 1; }
  d=$(mktemp -d) || return 1
  printf '%s\0' "$@" | SEC_SHELLCHECK_PHASE="$phase" xargs -0 -P "$jobs" -n 40 bash -c "$_SEC_SHELLCHECK_BATCH" \
    _ "$d" "$bin" "$sev" "$to" "$mem"
  local xrc=$? bad caps
  find "$d" -name 'b.*' ! -name '*.rc' ! -name '*.cap' ! -name '*.one' -exec cat {} + | LC_ALL=C sort -s -t: -k1,1 >"$log"
  bad=$(find "$d" -name '*.rc' -exec cat {} + | sort -u | tr '\n' ' ')
  caps=$(find "$d" -name '*.cap' -exec cat {} + | LC_ALL=C sort)
  rm -rf "$d"
  [[ "$xrc" -eq 0 && -z "$bad" && -z "$caps" ]] && return 0
  if [[ -n "$caps" ]]; then
    do_log "FATAL shellcheck: a file broke its cap (SEC_SHELLCHECK_TIMEOUT=${to} s, SEC_SHELLCHECK_MEM_KB=${mem} kB)"
    printf '%s\n' "$caps" >>"$log"
  fi
  [[ "$xrc" -eq 0 && -z "$bad" ]] || printf 'shellcheck tool error: exit %s(xargs %s)\n' "$bad" "$xrc" >>"$log"
  return 2
}

# One xargs batch: d bin sev to mem file... Exit 124/137 is timeout's (time
# cap), 251 is the GHC runtime's "out of memory" under ulimit -v (memory cap,
# measured with shellcheck 0.10.0); any other exit over 1 is a tool error.
# A runtime that refuses to start under the cap ("resource limit for virtual
# memory ... is too low", exit 1, seen on the CI runner's shellcheck) is the
# memory cap too, never exit 1's "findings" (SPL-8519: it passed silently).
# shellcheck disable=SC2016 # the batch's own bash -c expands it
_SEC_SHELLCHECK_BATCH='
  d="$1" bin="$2" sev="$3" to="$4" mem="$5"; shift 5
  sc() {
    local o="$1" r=0; shift
    ( ulimit -v "$mem" 2>/dev/null; exec timeout -k 10 "$to" "$bin" -S "$sev" -f gcc "$@" ) >"$o" 2>&1 || r=$?
    [[ "$r" -eq 1 ]] && grep -q "resource limit for virtual memory" "$o" && r=251
    return "$r"
  }
  over() { case "$1" in 124) echo "over the ${to} s time cap" ;; 137) echo "killed (the ${to} s time cap, or SIGKILL)" ;; 251) echo "over the ${mem} kB memory cap" ;; *) return 1 ;; esac; }
  out=$(mktemp "$d/b.XXXXXX") || exit 255
  rc=0; sc "$out" "$@" || rc=$?
  if why=$(over "$rc") && [[ "$#" -eq 1 ]]; then
    echo "shellcheck cap: $1: $why (exit $rc)" >"$out.cap"; : >"$out"; rc=0
  elif over "$rc" >/dev/null; then
    : >"$out"; rc=0
    for f in "$@"; do
      r=0; sc "$out.one" "$f" || r=$?
      if why=$(over "$r"); then echo "shellcheck cap: $f: $why (exit $r)" >>"$out.cap"
      else cat "$out.one" >>"$out"; [[ "$r" -le 1 ]] || rc=$r; fi
    done
    rm -f "$out.one"
  fi
  [[ "$rc" -le 1 ]] || echo "$rc" >"$out.rc"
  exit 0'

# Warning level is a RATCHET, not a wall (CLE-77915, refactor item 4): 328
# warnings sat below the error gate on 2026-10-01, most of them deliberate
# (a tilde in a message, `yes | cp`, a constant-word `case` membership test).
# Counts per (code, file) must equal .shellcheck-warning-baseline.txt: a NEW
# warning fails, and so does a fixed one until its line is lowered (r5-05).
# Counts, not line numbers, so ordinary edits do not churn.
# <log> is the -S warning output of the files (from _sec_shellcheck_par).
_sec_shellcheck_warn_ratchet() {
  local root="$1" log="$2" counts rc=0 f; shift 2
  local wbase="${SEC_SHELLCHECK_WARN_BASELINE:-$root/.shellcheck-warning-baseline.txt}"
  [[ -f "$wbase" ]] || { do_log "FATAL no $wbase -- the warning ratchet has nothing to hold"; return 1; }
  counts=$(mktemp)
  python3 - "$log" "$root" >"$counts" <<'PY' || rc=$?
import collections, re, sys
root = sys.argv[2].rstrip("/") + "/"
cur = collections.Counter()
for line in open(sys.argv[1]):
    m = re.match(r"^(.+?):\d+:\d+: (?:warning|error): .*\[(SC\d+)\]$", line.rstrip())
    if m:
        f = m.group(1)
        cur[(m.group(2), f[len(root):] if f.startswith(root) else f)] += 1
for (c, f), n in sorted(cur.items()):
    print(f"{c}|{f}|{n}")
PY
  [[ "$rc" -eq 0 ]] || { do_log "FATAL shellcheck warning ratchet could not read $log (exit $rc)"; rm -f "$counts"; return 1; }
  # A touched-files scan holds only those files' lines; a whole-tree scan holds
  # every line under the trees, a deleted file's included.
  local scope=()
  if [[ -n "${SEC_SHELLCHECK_FILES:-}" ]]; then
    for f in "$@"; do scope+=("${f#"$root"/}"); done
  else
    read -r -a scope <<<"$_SEC_SHELLCHECK_TREES"
  fi
  _sec_baseline_gate shellcheck "$counts" "$wbase" "${scope[@]}" || rc=1
  rm -f "$counts"
  return "$rc"
}
