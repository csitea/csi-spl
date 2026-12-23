#!/usr/bin/env bash
#------------------------------------------------------------------------------
# ci-hub-pg-need.sh - does a workflow 10 push need the hub Postgres gate
# (job hub-pg)? SPL-9085, spec 206 (gate-savings-measure-2026-12-22.md rank 3).
#
#   ci-hub-pg-need.sh --select <jobs.tsv>
#     On the checked-out HEAD. Prints ONE line, `run_hub_pg=true|false`, and
#     the reason on stderr. false ONLY when the files changed since the PG
#     BASE touch no store, auth or rdb path and none of the gate's own inputs.
#     The PG BASE is the head sha of the newest run in <jobs.tsv> (classify's
#     rows, `<run> TAB <sha> TAB <job> TAB <conclusion>`, newest run first)
#     whose Postgres job (HPG_JOB) concluded success. A run that skipped it
#     is no base, so a store change stays in the range of
#     every push until the Postgres gate has really passed on it.
#   wf 10 then SKIPS job hub-pg (a skipped job is no success: wf 20's pg leg
#   runs its own suite, and ci-doc-only.sh --reuse passes over that run).
#
# THE RULE is local PRE_PUSH_TIER=auto's, reused, never copied:
# _PP_AUTO_FULL_PATHS and _pp_tier_auto in
# csi-spl-iac/src/bash/run/check-pre-push.func.sh. Plus the gate's own inputs
# (HPG_OWN_PATHS): this workflow, go.mod / go.sum (the pgx driver) and the
# hub's bash suites (hub-pg.tst.sh, run-all-tests.sh, the coverage floors).
# Anything unproven (no base listed, a failed diff) -> true.
#------------------------------------------------------------------------------
set -uo pipefail

HPG_JOB="hub: Postgres gate, pg coverage floor"
HPG_OWN_PATHS=".github/workflows/10_ci-quality.yml csi-spl-api/src/go/spool-hub-api/go.mod csi-spl-api/src/go/spool-hub-api/go.sum csi-spl-api/src/bash"

# shellcheck source=../run/check-pre-push.func.sh
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../run/check-pre-push.func.sh"

hpg_base() {  # <jobs.tsv> -> the PG base sha, or nothing
  [[ -r "$1" ]] || return 0
  awk -F'\t' -v j="$HPG_JOB" '$3 == j && $4 == "success" { print $2; exit }' "$1"
}

hpg_select() {  # <jobs.tsv>
  local base tier ch p
  base="$(hpg_base "$1")"
  if [[ -z "$base" ]]; then
    echo "run_hub_pg=true"; echo "ci-hub-pg-need: no green '$HPG_JOB' run listed: run it" >&2; return 0
  fi
  tier="$(_pp_tier_auto . "$base")"
  if [[ "$tier" == full\ * ]]; then
    echo "run_hub_pg=true"; echo "ci-hub-pg-need: base ${base:0:12}: ${tier#full }: run it" >&2; return 0
  fi
  ch="$(_pp_changed . "$base")" || { echo "run_hub_pg=true"; echo "ci-hub-pg-need: cannot diff against ${base:0:12}: run it" >&2; return 0; }
  for p in $HPG_OWN_PATHS; do
    if _pp_touches "$ch" "$p"; then
      echo "run_hub_pg=true"; echo "ci-hub-pg-need: base ${base:0:12}: touches $p (the gate's own input): run it" >&2; return 0
    fi
  done
  echo "run_hub_pg=false"; echo "ci-hub-pg-need: base ${base:0:12}: ${tier#fast }, nor the gate's own inputs: not needed" >&2
}

case "${1:-}" in
  --select) hpg_select "${2:-}" ;;
  *) echo "usage: ci-hub-pg-need.sh --select <jobs.tsv>" >&2; exit 2 ;;
esac
