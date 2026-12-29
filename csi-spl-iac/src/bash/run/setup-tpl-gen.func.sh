#!/bin/bash
#------------------------------------------------------------------------------
# @description Clone tpl-gen at the pinned cnf/tpl-gen.ref into the git-ignored
# @description sibling $APP_PATH/tpl-gen and build its local .venv, the exact
# @description layout do_tpl_gen and tf-steps-render-and-validate.tst.sh read.
# @description Idempotent: a clone already at the pin is kept; a clone at any
# @description other sha is REFUSED, never moved (it may be someone's work).
# @description A venv counts only when its python imports the packages; one that
# @description does not (a python upgrade) is moved aside to .venv.broken[.N]
# @description and built anew (SPL-10022).
# @description The CI iac-suite job (10_ci-quality.yml) runs this action.
# @param TPL_GEN_REPO_URL (required) - the tpl-gen git remote
# @param TPL_GEN_PATH (optional) - default: $APP_PATH/tpl-gen
# @param TPL_GEN_PIP_PKGS (optional) - default: the do_tpl_gen dependency list; each one's import name is its pip name (pyyaml: yaml)
# @example TPL_GEN_REPO_URL=https://github.com/<ORG>/tpl-gen.git ./run -a do_setup_tpl_gen
#------------------------------------------------------------------------------
do_setup_tpl_gen() {
  : "${TPL_GEN_REPO_URL:?TPL_GEN_REPO_URL must be set (no default) -- e.g. https://github.com/<ORG>/tpl-gen.git}"
  local tpl_gen="${TPL_GEN_PATH:-$APP_PATH/tpl-gen}"
  local py_proj="$tpl_gen/src/python/tpl-gen"
  local pkgs="${TPL_GEN_PIP_PKGS:-$_TPL_GEN_PKGS}"
  local want have
  want=$(<"$PROJ_PATH/cnf/tpl-gen.ref") || return 1
  [[ "$want" =~ ^[0-9a-f]{40}$ ]] || { do_log "FATAL cnf/tpl-gen.ref is not a full sha: $want"; return 1; }

  if [[ -d "$tpl_gen/.git" ]]; then
    have=$(git -C "$tpl_gen" rev-parse HEAD) || return 1
    [[ "$have" == "$want" ]] || {
      do_log "FATAL $tpl_gen is at $have, not the pinned $want -- move it yourself, this action never does"
      return 1
    }
    do_log "INFO tpl-gen already at the pinned $want"
  else
    [[ -e "$tpl_gen" ]] && { do_log "FATAL $tpl_gen exists and is not a git clone"; return 1; }
    git clone -q "$TPL_GEN_REPO_URL" "$tpl_gen" || { do_log "FATAL git clone of tpl-gen failed"; return 1; }
    git -C "$tpl_gen" -c advice.detachedHead=false checkout -q "$want" || { do_log "FATAL cannot check out $want"; return 1; }
    do_log "INFO cloned tpl-gen at the pinned $want"
  fi

  _tpl_gen_venv_setup "$py_proj" "$pkgs"
}

_TPL_GEN_PKGS="jinja2 pyyaml jq colorama rich pprintjson requests"

# rc 0 when the venv's python runs and imports the packages, else rc 1 and one
# line that says why. The pre-push part cnf asks it too (_pp_tpl_gen_dir).
_tpl_gen_venv_ok() {  # <venv> [<pip packages>]
  local out
  [[ -x "$1/bin/python" ]] || { echo "no python in $1"; return 1; }
  # shellcheck disable=SC2086
  out="$(timeout 60 "$1/bin/python" -c '
import importlib, re, sys
for p in sys.argv[1:]:
    n = re.split(r"[^\w.-]", p)[0].lower().replace("-", "_")
    importlib.import_module({"pyyaml": "yaml"}.get(n, n))' ${2:-$_TPL_GEN_PKGS} 2>&1)" && return 0
  out="${out##*$'\n'}"
  echo "${out:-the python of $1 does not run}"
  return 1
}

# Keep a venv that works, else move it aside and build a new one. A subshell
# under a lock on the project dir: of two runs at once the second finds the
# first one's venv. A build that fails leaves no half-made venv behind.
_tpl_gen_venv_setup() {  # <python project dir> <pip packages>
  mkdir -p "$1" || return 1
  (
    venv="$1/.venv" aside="$1/.venv.broken" n=0
    flock -w 900 9 || { do_log "FATAL another run holds the lock on $1 for 900 s"; exit 1; }
    if why="$(_tpl_gen_venv_ok "$venv" "$2")"; then do_log "INFO tpl-gen venv already at $venv"; exit 0; fi
    if [[ -L "$venv" || -n "$(ls -A "$venv" 2>/dev/null)" ]]; then
      while [[ -e "$aside" || -L "$aside" ]]; do n=$((n + 1)); aside="$1/.venv.broken.$n"; done
      mv -T "$venv" "$aside" || { do_log "FATAL cannot move the broken $venv aside"; exit 1; }
      do_log "WARN the tpl-gen venv cannot render ($why): moved aside to $aside, building a new one"
    fi
    # shellcheck disable=SC2086
    if ! python3 -m venv "$venv"; then why="python3 -m venv failed"
    elif ! "$venv/bin/pip" install -q $2; then why="pip install of the tpl-gen dependencies failed"
    elif why="$(_tpl_gen_venv_ok "$venv" "$2")"; then do_log "INFO built the tpl-gen venv at $venv"; exit 0
    fi
    rm -rf "$venv"
    do_log "FATAL no tpl-gen venv: $why"
    exit 1
  ) 9<"$1"
}
