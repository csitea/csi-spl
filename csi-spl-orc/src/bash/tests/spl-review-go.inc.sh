#!/usr/bin/env bash
#------------------------------------------------------------------------------
# What spl-review-go.tst.sh loads (SPL-9478). run() used to source every lib
# and run file, 904 of them, on each of its about 600 calls: about 0.85 s a
# call, and each fork of the action then copied that large shell. Not a test.
#
# RG_SOURCES: the files do_spl_review_go reaches in these cases, from a trace
# of every case. A call of a function of a file that is not listed is written
# to $T/unlisted and fails the test (rg_unlisted), so a case never passes
# because a function was missing: add the file here.
#------------------------------------------------------------------------------
# shellcheck disable=SC2034 # the test passes it to run()
RG_SOURCES="lib/bash/funcs/require-bin lib/bash/funcs/spl-cloud-cnf lib/bash/funcs/spl-desk-box
  lib/bash/funcs/spl-run-paths src/bash/run/spl-asks-open src/bash/run/spl-dispatch-lease
  src/bash/run/spl-lane-map src/bash/run/spl-lane-phase src/bash/run/spl-n-notes-queue
  src/bash/run/spl-review-go src/bash/run/spl-review-go-hand src/bash/run/spl-review-go-lander
  src/bash/run/spl-review-go-lost src/bash/run/spl-review-line-check src/bash/run/spl-review-line-shown
  src/bash/run/spl-review-verdict src/bash/run/spl-risk-tier src/bash/run/spl-spawn-place"

# rg_unlisted: one fail per called function that only an unlisted file defines
rg_unlisted() {
  local fn
  while read -r fn; do
    grep -qsE "^[[:space:]]*(function[[:space:]]+)?${fn//./\\.}[[:space:]]*\\(\\)" "$PROJ_ROOT"/lib/bash/funcs/*.func.sh "$PROJ_ROOT"/src/bash/run/*.func.sh &&
      fail "RG_SOURCES (spl-review-go.inc.sh) does not list the file that defines $fn"
  done < <(sort -u "$T/unlisted" 2>/dev/null)
}

# RG_SH: the shell of a run (SPL-10288). To load RG_SOURCES took 0.12 s on each
# of the about 690 runs. So one shell loads them once (rg_serve) and forks per
# run: a fork has the functions as loaded and nothing of an earlier run.
# shellcheck disable=SC2016 # RG_SH is single-quoted on purpose: another shell expands it
RG_SH='
    set -uo pipefail
    # the real do_log (run.sh) writes these globals; a caller local of the same name takes the write (b27-01)
    do_log() { read -r type_of_msg action rest_of_msg <<<"$*"; msg=" [$type_of_msg] $*"; echo "$*"; }
    do_require_bin() { return 0; }
    # SPL-10288: the sources below ask for 17 dirnames a call; a plain absolute path needs no process
    dirname() { if [[ $# == 1 && "$1" == /?*/?* && "$1" != *//* && "$1" != */ ]]; then printf "%s\n" "${1%/*}"; else command dirname "$@"; fi; }
    # the cnf files of the tree do not change during the test: each answer of yq on them is kept
    yq() {
      local k="$RG_YQ/${*//\//%}" a
      [[ "$*" == "-r "*" $APP_PATH/"*.yaml && ${#k} -lt 250 ]] || { command yq "$@"; return; }
      [[ -s "$k" ]] || { a="$(command yq "$@")" || return; printf "%s\n" "$a" >"$k.$BASHPID" && mv "$k.$BASHPID" "$k"; }
      printf "%s\n" "$(<"$k")"
    }
    for f in $RG_SOURCES; do source "$PROJ_PATH/$f.func.sh" || { echo "FATAL cannot source $f"; exit 97; }; done
    command_not_found_handle() { echo "$1" >>"$RG_UNLISTED"; echo "bash: $1: command not found" >&2; return 127; }
    source "$0" || { echo "FATAL cannot source $0"; exit 97; }
    while [[ -n "${RG_REQ:-}" ]] && read -r _; do
      mapfile -t -d "" rg_env <"$RG_REQ"
      ( unset RG_REQ; export "${rg_env[@]}"; unset rg_env; eval "${RUN_PRE:-}"; do_spl_review_go ) </dev/null >"$RG_OUT" 2>&1
      echo "$?"
    done
    [[ -z "${RG_REQ:-}" ]] || exit 0
    eval "${RUN_PRE:-}"
    do_spl_review_go'

# rg_serve <VAR=value>...: start the shell that has all loaded; it ends with the test
rg_serve() {
  RG_FUNC="$FUNC"; mkdir -p "$T/yq"
  declare -px >"$T/rg.env"; mapfile -t RG_ENV <"$T/rg.env"
  coproc RG { exec env "$@" RG_REQ="$T/rg.req" RG_OUT="$T/out" bash -c "$RG_SH" "$FUNC" 2>"$T/rg.err"; }
}
# rg_run <VAR=value>...: one run with these in its environment; output in $T/out, rc returned.
# A fresh shell runs it when the loading itself could differ: another copy of the
# action, another exported environment, a variable the files read as they load.
rg_run() {
  local rc now
  declare -px >"$T/rg.env"; mapfile -t now <"$T/rg.env"
  if [[ "$FUNC" == "$RG_FUNC" && "${now[*]}" == "${RG_ENV[*]}" && ! " ${*%%=*} " =~ $RG_LOAD_RX ]]; then
    printf '%s\0' "$@" >"$T/rg.req"
    echo >&"${RG[1]}" && read -r rc <&"${RG[0]}" && return "$rc"
    cat "$T/rg.err" >"$T/out"; return 97
  fi
  env "$@" bash -c "$RG_SH" "$FUNC" >"$T/out" 2>&1
}
RG_LOAD_RX=' (PATH|SPOOL_BOX_ENV) '
