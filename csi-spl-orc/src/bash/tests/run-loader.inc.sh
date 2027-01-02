#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Shared run-file loader of the orc tests (SPL-10288). A shell that sources all
# 884 src/bash/run/*.func.sh pays about 1 s; a test names the few it needs:
#   source "$TEST_DIR/run-loader.inc.sh"; rl_init "<run-file stem>..."   (after T, PROJ_ROOT)
#   in each bash -c, in place of the loop over every file: source "$RL_LOAD"
#   once, at the end:                  rl_check "<case label>"
# rl_init also lists the run files whose functions the lib files or the listed
# files probe (declare -F, type -t, command -v): without them a probe takes
# another branch in silence and no handler fires. One level: those files' own
# probes are not followed (the closure is 87 files and 24 s of grep).
# rl_check is red when a function of a run file left out was called (it names
# the file), when a shell sourced a run file the load itself does not (dirname
# starts, counted in processes, never seconds), when a function loaded has
# another body than with every run file, or when a function the test defined
# before the load is in a run file left out. CONTROL: one shell with every run
# file (RL_RUN=) is counted. Not a test itself: run-loader.tst.sh tests it.
#------------------------------------------------------------------------------
rl_init() {
  RL_RUN="$1" RL_DIR="$T/run-loader" RL_ROOT="$PROJ_ROOT"
  local s; RL_OWN="$RL_RUN"
  for s in $(rl_probed_files); do [[ " $RL_RUN " == *" $s "* ]] || RL_RUN+=" $s"; done
  RL_LOAD="$RL_DIR/load.sh"
  mkdir -p "$RL_DIR/bin"
  printf '#!/bin/sh\necho "$*" >>%q\nexec %q "$@"\n' "$RL_DIR/dirname" "$(command -v dirname)" >"$RL_DIR/bin/dirname"
  chmod +x "$RL_DIR/bin/dirname"
  cat >"$RL_LOAD" <<'EOF_RL'
command_not_found_handle() {
  local f hit=""
  if [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    for f in $(grep -lE "^[[:space:]]*(function[[:space:]]+)?$1[[:space:]]*\(\)" "$RL_ROOT"/src/bash/run/*.func.sh); do hit+=" ${f##*/}"; done
  fi
  [[ -z "$hit" ]] || echo "$1 (in$hit)" >>"$RL_DIR/missing"
  echo "$1: command not found" >&2; return 127
}
declare -F | sed 's/^declare -f[a-z]* //' >>"$RL_DIR/pre"
case ":$PATH:" in *":$RL_DIR/bin:"*) ;; *) PATH="$RL_DIR/bin:$PATH" ;; esac
rl_runs=("$RL_ROOT"/src/bash/run/*.func.sh)
[[ -z "$RL_RUN" ]] || { read -ra rl_runs <<<"$RL_RUN"; rl_runs=("${rl_runs[@]/#/$RL_ROOT/src/bash/run/}"); rl_runs=("${rl_runs[@]/%/.func.sh}"); }
for rl_f in "$RL_ROOT"/lib/bash/funcs/*.func.sh "${rl_runs[@]}"; do
  [[ -f "$rl_f" ]] || { echo "nofile ${rl_f##*/}" >>"$RL_DIR/missing"; echo "run-loader: no $rl_f" >&2; exit 97; }
  source "$rl_f"
done
unset rl_f rl_runs
EOF_RL
  PATH="$RL_DIR/bin:$PATH"
  export RL_RUN RL_OWN RL_DIR RL_ROOT RL_LOAD PATH
}

# rl_off <allow file> < dirname lines -> how many came from a run file not in it
rl_off() {
  awk 'NR == FNR { a[$0]; next }
    match($0, /\/src\/bash\/run\/[^\/]+\.func\.sh$/) { if (!(substr($0, RSTART + 14, RLENGTH - 22) in a)) c++ }
    END { print c + 0 }' "$1" -
}

# rl_probed -> the names the lib files and the test's own run files probe
rl_probed() {
  local s files=("$RL_ROOT"/lib/bash/funcs/*.func.sh)
  for s in $RL_OWN; do files+=("$RL_ROOT/src/bash/run/$s.func.sh"); done
  grep -ohE '(declare -F|type -t|command -v) +"?[A-Za-z_][A-Za-z0-9_]*' "${files[@]}" 2>/dev/null | sed -E 's/.* "?//'
}

# rl_probed_files -> the stems of the run files that define a name rl_probed prints
rl_probed_files() {
  local name f
  for name in $(rl_probed | sort -u); do
    for f in $(grep -lE "^[[:space:]]*(function[[:space:]]+)?${name}[[:space:]]*\(\)" "$RL_ROOT"/src/bash/run/*.func.sh); do basename "$f" .func.sh; done
  done | sort -u
}

rl_check() {
  local label="$1" n n0 c rc name f hit=""
  [[ ! -s "$RL_DIR/missing" ]] && pass "$label: no function is missing from the run list" ||
    fail "$label: add to the run list the file of: $(sort -u "$RL_DIR/missing" | xargs)"
  for name in $(sort -u "$RL_DIR/pre" 2>/dev/null); do
    for f in $(grep -lE "^[[:space:]]*(function[[:space:]]+)?${name}[[:space:]]*\(\)" "$RL_ROOT"/src/bash/run/*.func.sh); do
      [[ " $RL_RUN " == *" $(basename "$f" .func.sh) "* ]] || hit+=" $name (${f##*/})"
    done
  done
  [[ -z "$hit" ]] && pass "$label: no function defined before the load is in a run file left out" ||
    fail "$label: defined before the load and in a run file left out:$hit"
  # the load alone: the run files it sources (the list and what they source) are allowed
  touch "$RL_DIR/dirname"; n0=$(wc -l <"$RL_DIR/dirname")
  bash -c 'source "$RL_LOAD"; declare -f' >"$RL_DIR/sub.f" 2>>"$RL_DIR/check.err"
  { printf '%s\n' $RL_RUN; tail -n +$((n0 + 1)) "$RL_DIR/dirname" | sed -nE 's#.*/src/bash/run/([^/]+)\.func\.sh$#\1#p'; } | sort -u >"$RL_DIR/allow"
  n=$(head -n "$n0" "$RL_DIR/dirname" | rl_off "$RL_DIR/allow")
  [[ $n -eq 0 ]] && pass "$label: no shell sourced a run file off the list" ||
    fail "$label: $n dirname starts from run files off the list, want 0: is every run file sourced again?"
  n0=$(wc -l <"$RL_DIR/dirname")
  RL_RUN='' bash -c 'source "$RL_LOAD"; declare -f' >"$RL_DIR/all.f" 2>>"$RL_DIR/check.err"; rc=$?
  c=$(tail -n +$((n0 + 1)) "$RL_DIR/dirname" | rl_off "$RL_DIR/allow")
  [[ $rc -eq 0 && $c -gt 0 ]] && pass "$label: CONTROL one shell with every run file: $c such starts" ||
    fail "$label: CONTROL rc=$rc, every run file sourced and $c counted"
  hit=$(awk 'NR == FNR { a[$0]; next } !($0 in a) { print $1 }' RS='\n}\n' "$RL_DIR/all.f" "$RL_DIR/sub.f" | xargs)
  [[ -s "$RL_DIR/sub.f" && -z "$hit" ]] && pass "$label: each function loaded has the body it has with every run file" ||
    fail "$label: another body than with every run file: ${hit:-no functions}"
}
