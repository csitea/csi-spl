#!/usr/bin/env bash
#------------------------------------------------------------------------------
# ci-doc-only.sh - classify a push for workflow 10: which PARTS' jobs it needs.
#
#   ci-doc-only.sh <base-sha> <head-sha>
#     Prints ONE line, `parts=<list>`: the parts whose jobs the changes in
#     <base>..<head> need, from {cnf hub iac orc polyglot wui}, sorted, space-separated;
#     `parts=all` for the full gate; `parts=` (empty) for a docs-only push (the
#     express docs lane: owner, t1 a477c187, msgs 50a349f4 + 31e00aee).
#
#   ci-doc-only.sh --select <head-sha> <jobs.tsv>
#     Per-JOB base (spec 133 seat C rule 4). <jobs.tsv> holds the jobs of recent
#     finished wf 10 runs on master, NEWEST RUN FIRST, one per line:
#     `<run id> TAB <head sha> TAB <job name> TAB <conclusion>`. A part's base
#     is the head sha of the newest run where it had a job and EVERY one of its
#     jobs concluded success (a skipped job is not a success). Prints one line
#     per part, `run_<part>=true|false`; false ONLY when the part is proven
#     untouched since its own base.
#     ONE rightly skipped job (SPL-9525): the hub Postgres gate (HPG_JOB),
#     which classify skips on purpose when no store, auth or rdb path changed
#     (SPL-9085). A run whose other hub jobs passed and whose Postgres job was
#     skipped is a hub base ONLY when ci-hub-pg-need.sh --select on the same
#     list says run_hub_pg=false now, i.e. no such path changed since the
#     last run where that job really passed: then its skip was right, and so
#     is skipping it again. Anything else (the gate is needed, the check
#     fails, a skip by an error or a cancel that left a store change in the
#     range) keeps the old rule: that run is no hub base.
#
#   ci-doc-only.sh --reuse <head-sha> <jobs.tsv>
#     The scheduled full run (SPL-6385, ci-volume-2026-11-24.md section 3 A1b).
#     <jobs.tsv> as for --select, the finished runs on <head-sha>, newest first.
#     The newest run on <head-sha> that ran every part (no part job skipped)
#     decides: every part job success and no other job red -> `run_<part>=false`
#     for every part and `reused=<run id>`; red or cancelled -> every part runs.
#     A run that skipped a part (a docs push, an earlier reuse) proves nothing
#     and is passed over, and so is a run with no `wui: browser e2e` job (a
#     mapped push run of A2 ran only some e2e files) or no `orc: hermetic
#     action tests` job (a mapped push run of A3 ran only some orc test
#     files); none left -> every part runs, as before A1b.
#
# Why a per-part base: the express lane's base was the last GREEN gate, and on
# a trunk that is red 96 % of the time it fired 0 of 51 times (spec 133 seat C,
# section 1.3). Per part, a red hub job keeps running until it is green, while
# a wui-only push no longer waits for a green hub before skipping hub.
#
# Owner order (t1 f67e3656, msg 52474112, CI action 1): a push that touches
# only one part runs that part's jobs, plus the cheap always-on jobs. The full
# gate stays on the hourly run and on any change to the workflow or shared test
# infra. By FILES, never by author. Reason lines go to stderr. Exits 0 with a
# verdict; any other exit is an error the caller must read as the full gate.
#
# The PART MAP (seat C section 2.2, dir level, plus its fail-safe rules 1-3):
#   - the full gate: .github/**, the gate's own code (this file, gate-fail-fast,
#     docker-pull-mirror, any run-all-tests/run-ci-tests/changed-tests and test
#     lib), the dispatchers and shared libs (csi-spl-*/run, src/bash/run/run.sh,
#     csi-spl-*/lib/**), go.mod/go.sum, the wui package.json/lockfile,
#     .version, csi-spl-cnf/** (cnf feeds every part), and any path no rule
#     maps;
#   - check-pre-push.func.sh (the source of the wui list) -> its iac parts
#     plus wui: wui runs whatever the list now says, and no hub job reads it
#     (spec 133 round 6: 11 edits in 3 days, each one a full gate);
#   - a *.md outside csi-spl-wui/ and .github/: nothing (the express lane),
#     unless the wui unit tests read it (below); one exception,
#     csi-spl-doc/doc/md/AGENTS_WORKFLOW.md -> orc: the wf 10 job
#     delivery-graph fails a hand edit of it (spec 211 section 2, SPL-8661);
#   - csi-spl-api, csi-spl-rdb -> hub orc iac  (orc builds the spool binary)
#   - csi-spl-wui              -> wui iac orc
#   - csi-spl-polyglot         -> polyglot iac  (the iac tests sweep the whole tree)
#   - csi-spl-iac              -> iac orc cnf
#   - csi-spl-orc              -> orc iac cnf hub  (hub runs the gate scripts)
#   - csi-spl-doc (not .md)    -> iac orc
#   - plus wui for every repo file the wui unit tests read (_pp_wui_external
#     of check-pre-push.func.sh, the pre-push map: one source of truth), the
#     blog posts, and the scripts the e2e and generate jobs run (WUI_EXTRA).
#   CI_WUI_EXTERNAL (space-separated) replaces the computed wui list (tests).
#
# THE FILE-TYPE MAP (SPL-8313, owner HUM-10 2026-12-17: bash checks only for
# *.sh or the cnf yaml, python only for *.py, terraform only for *.tf), a
# SWITCH, OFF by default: CI_PARTS_BY_TYPE=1 (wf 10 sets it on a push only,
# from repo var SPOOL_CI_PARTS_BY_TYPE; the owner decides when it goes on:
# it lowers per-commit coverage, the scheduled full run stays the net).
# With it, before the rules above:
#   - csi-spl-cnf/csi-spl/** data (.yaml .yml .json .tfvars) -> cnf iac orc hub
#     (the render, the bash suites and the hub tests that read the cnf), plus
#     wui ONLY for the files the wui unit tests list: a cnf yaml no longer
#     selects every part (the browser e2e shards were 45 % of the gate
#     job minutes of the last 50 runs);
#   - a csi-spl-orc *.py -> orc iac (its mapped tests, py-cleancode);
#   - a csi-spl-iac/src/terraform .tf/.tfvars/.tftpl -> iac orc (the tf tests,
#     the orc tests of the step map); no cnf;
#   - a .github/workflows file other than 10_ci-quality.yml -> iac (the
#     workflow tests); wf 10 itself, the actions and the rest of .github stay
#     the full gate.
#
# FAILS SAFE: anything it cannot prove is the full gate:
#   - an empty or all-zero base (a new branch, a first push), or a base or
#     head git cannot read (a force-push past a commit the clone lacks);
#   - a base that is not an ancestor of the head (a force-push);
#   - a merge commit anywhere in the range;
#   - an empty diff, or a git error while listing it.
# A rename counts both sides (--no-renames lists the old path deleted + the new
# one added). Gate: csi-spl-iac/src/bash/tests/ci-doc-only.tst.sh.
#------------------------------------------------------------------------------
set -uo pipefail

PARTS=(cnf hub iac orc polyglot wui)
# The one job that may be skipped on purpose inside a part (SPL-9525), and the
# script that proves the skip was right; the name is HPG_JOB of that script.
HPG_JOB="hub: Postgres gate, pg coverage floor"
HPG_NEED="${CI_HUB_PG_NEED:-$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../csi-spl-iac/src/bash/scripts/ci-hub-pg-need.sh}"
WUI_EXTRA=(
  csi-spl-doc/blog
  csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json
  csi-spl-orc/src/bash/scripts/perf-budget.py
  csi-spl-orc/src/bash/scripts/render.sh
  csi-spl-orc/src/bash/scripts/render-wui-firebase-json.sh
  csi-spl-orc/src/bash/scripts/wui-e2e-mock-serve.sh
)

verdict() {  # <parts> <reason>
  echo "parts=$1"
  echo "ci-doc-only: parts=$1 - $2" >&2
  exit 0
}

# The repo files the wui jobs read outside csi-spl-wui/ (globs allowed).
wui_external() {
  if [[ -n "${CI_WUI_EXTERNAL+x}" ]]; then
    tr ' ' '\n' <<<"$CI_WUI_EXTERNAL"
  elif [[ -f csi-spl-iac/src/bash/run/check-pre-push.func.sh ]]; then
    # shellcheck source=/dev/null
    (. csi-spl-iac/src/bash/run/check-pre-push.func.sh >/dev/null 2>&1 && _pp_wui_external .) | tr ' ' '\n'
  fi
  printf '%s\n' "${WUI_EXTRA[@]}"
}

# 0 when <path> is one of <entries> or under one of them (an entry may be a glob).
listed() {  # <path> <entry>...
  local f="$1" e; shift
  for e in "$@"; do
    [[ -n "$e" ]] || continue
    # shellcheck disable=SC2053 # an entry is a glob on purpose
    [[ "$f" == $e || "$f" == "$e"/* ]] && return 0
  done
  return 1
}

# The file-type map (CI_PARTS_BY_TYPE=1): the parts of <path>, rc 1 when no
# typed rule covers it (then the dir rules decide).
typed_part_of() {  # <path> <wui entry>...
  local f="$1"; shift
  case "$f" in
    csi-spl-cnf/csi-spl/*.yaml | csi-spl-cnf/csi-spl/*.yml | csi-spl-cnf/csi-spl/*.json | csi-spl-cnf/csi-spl/*.tfvars)
      echo cnf iac orc hub; listed "$f" "$@" && echo wui; return 0 ;;
    csi-spl-orc/*.py) echo orc iac; listed "$f" "$@" && echo wui; return 0 ;;
    csi-spl-iac/src/terraform/*.tf | csi-spl-iac/src/terraform/*.tfvars | csi-spl-iac/src/terraform/*.tftpl)
      echo iac orc; return 0 ;;
    .github/workflows/10_ci-quality.yml) return 1 ;;
    .github/workflows/*.yml | .github/workflows/*.yaml) echo iac; return 0 ;;
  esac
  return 1
}

# Prints the parts one path needs, `all`, or nothing.
part_of() {  # <path> <wui entry>...
  local f="$1"; shift
  [[ "${CI_PARTS_BY_TYPE:-0}" == 1 ]] && typed_part_of "$f" "$@" && return
  # a part's own dispatcher or shared lib (csi-spl-orc/lib/**, not a feature's lib/)
  [[ "$f" =~ ^csi-spl-[a-z]+/(run|lib/.*)$ ]] && { echo all; return; }
  case "$f" in
    .github/* | .version | csi-spl-cnf/* | */src/bash/run/run.sh \
      | */go.mod | */go.sum | csi-spl-wui/package.json | csi-spl-wui/pnpm-lock.yaml \
      | */run-all-tests.sh | */run-ci-tests.sh | */changed-tests.sh | */test-lib.inc.sh | */lib.inc.sh \
      | csi-spl-orc/src/bash/scripts/ci-doc-only.sh | csi-spl-orc/src/bash/scripts/gate-fail-fast.sh \
      | csi-spl-orc/src/bash/scripts/docker-pull-mirror.sh)
      echo all; return ;;
  esac
  [[ "$f" == csi-spl-iac/src/bash/run/check-pre-push.func.sh ]] && echo wui
  listed "$f" "$@" && echo wui
  case "$f" in
    csi-spl-wui/*)                 echo wui iac orc ;;
    csi-spl-polyglot/*)            echo polyglot iac ;;
    csi-spl-doc/doc/md/AGENTS_WORKFLOW.md) echo orc ;;
    *.md)                          ;;
    csi-spl-api/* | csi-spl-rdb/*) echo hub orc iac ;;
    csi-spl-iac/*)                 echo iac orc cnf ;;
    csi-spl-orc/*)                 echo orc iac cnf hub ;;
    csi-spl-doc/*)                 echo iac orc ;;
    *)                             echo all ;;
  esac
}

# parts <base> <head>: the verdict line for <base>..<head>.
parts() {
  local base="$1" head="$2" files f p merges n=0
  [[ -n "$head" ]] || verdict all "no head sha"
  [[ -n "$base" && ! "$base" =~ ^0+$ ]] || verdict all "no base sha (new branch or first push)"
  git cat-file -e "$base^{commit}" 2>/dev/null || verdict all "base $base is not readable here"
  git cat-file -e "$head^{commit}" 2>/dev/null || verdict all "head $head is not readable here"
  git merge-base --is-ancestor "$base" "$head" 2>/dev/null || verdict all "base is not an ancestor of head (force-push)"

  merges=$(git rev-list --min-parents=2 "$base..$head" 2>/dev/null) || verdict all "git rev-list failed"
  [[ -z "$merges" ]] || verdict all "a merge commit is in the range"

  files=$(git diff --no-renames --name-only -z "$base" "$head" 2>/dev/null | tr '\0' '\n') \
    || verdict all "git diff failed"
  [[ -n "$files" ]] || verdict all "empty diff"

  local -a wui=()
  mapfile -t wui < <(wui_external)
  local -A need=()
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    n=$((n + 1))
    for p in $(part_of "$f" "${wui[@]}"); do
      [[ "$p" == all ]] && verdict all "$f needs the full gate"
      need[$p]=1
    done
  done <<<"$files"
  local out=""
  for p in "${PARTS[@]}"; do [[ -n "${need[$p]:-}" ]] && out+="${out:+ }$p"; done
  verdict "$out" "$n path(s) since ${base:0:12}"
}

# select_parts <head> <jobs.tsv>: run_<part>= per part, each from its own base.
select_parts() {
  local head="$1" tsv="$2" p base line run sha name concl pg_ok=""
  local -A has=() bad=() seen=() basesha=() pgskip=()
  local -a order=()
  if [[ -r "$tsv" ]]; then
    while IFS=$'\t' read -r run sha name concl; do
      [[ -n "$run" && -n "$sha" ]] || continue
      [[ -n "${seen[$run]:-}" ]] || { seen[$run]=1; order+=("$run"); basesha[$run]=$sha; }
      [[ "$name" == *:* ]] || continue
      p=${name%%:*}
      [[ " ${PARTS[*]} " == *" $p "* ]] || continue
      if [[ "$name" == "$HPG_JOB" && "$concl" == skipped ]]; then pgskip[$run]=1; continue; fi
      if [[ "$concl" == success ]]; then has[$run.$p]=1; else bad[$run.$p]=1; fi
    done <"$tsv"
  fi
  for p in "${PARTS[@]}"; do
    base=""
    for run in "${order[@]}"; do
      [[ -n "${has[$run.$p]:-}" && -z "${bad[$run.$p]:-}" ]] || continue
      if [[ "$p" == hub && -n "${pgskip[$run]:-}" ]]; then
        [[ -n "$pg_ok" ]] || pg_ok=$(bash "$HPG_NEED" --select "$tsv" 2>/dev/null) || pg_ok=error
        [[ "$pg_ok" == run_hub_pg=false ]] || continue
        echo "ci-doc-only: hub: run $run skipped '$HPG_JOB' rightly (no store, auth or rdb change since its last pass)" >&2
      fi
      base=${basesha[$run]}; break
    done
    if [[ -z "$base" ]]; then
      echo "run_$p=true"; echo "ci-doc-only: $p: no green $p run listed: run it" >&2; continue
    fi
    line=$(parts "$base" "$head" 2>/dev/null) || line="parts=all"
    if [[ "$line" != parts=* || "$line" == parts=all || " ${line#parts=} " == *" $p "* ]]; then
      echo "run_$p=true"; echo "ci-doc-only: $p: base ${base:0:12}, $line: run it" >&2
    else
      echo "run_$p=false"; echo "ci-doc-only: $p: base ${base:0:12}, $line: skip" >&2
    fi
  done
  exit 0
}

# reuse_full <head> <jobs.tsv>: no part when <head> already had a green full gate.
reuse_full() {
  local head="$1" tsv="$2" run sha name concl p full
  local -A seen=() has=() skip=() bad=() e2e=() orc=()
  local -a order=()
  if [[ -n "$head" && -r "$tsv" ]]; then
    while IFS=$'\t' read -r run sha name concl; do
      [[ -n "$run" && "$sha" == "$head" ]] || continue
      [[ -n "${seen[$run]:-}" ]] || { seen[$run]=1; order+=("$run"); }
      [[ "$concl" == success || "$concl" == skipped ]] || bad[$run]=1
      p=${name%%:*}
      [[ "$name" == *:* && " ${PARTS[*]} " == *" $p "* ]] || continue
      has[$run.$p]=1
      [[ "$concl" != skipped ]] || skip[$run.$p]=1
      [[ "$name" != "wui: browser e2e"* || "$concl" == skipped ]] || e2e[$run]=1
      [[ "$name" != "orc: hermetic action tests"* || "$concl" == skipped ]] || orc[$run]=1
    done <"$tsv"
  fi
  for run in "${order[@]}"; do
    full=1
    for p in "${PARTS[@]}"; do [[ -n "${has[$run.$p]:-}" && -z "${skip[$run.$p]:-}" ]] || full=0; done
    [[ -n "${e2e[$run]:-}" && -n "${orc[$run]:-}" ]] || full=0
    [[ -z "${bad[$run]:-}" ]] || break
    if (( full )); then
      for p in "${PARTS[@]}"; do echo "run_$p=false"; done
      echo "reused=$run"
      echo "ci-doc-only: ${head:0:12} had a green all-parts gate, run $run: no part runs" >&2
      exit 0
    fi
    echo "ci-doc-only: run $run on ${head:0:12} skipped a part, the full browser e2e or the full orc suite: not a full gate, passed over" >&2
    run=""
  done
  for p in "${PARTS[@]}"; do echo "run_$p=true"; done
  if [[ -n "${run:-}" ]]; then
    echo "ci-doc-only: the newest gate on ${head:0:12}, run $run, was red or cancelled: every part runs" >&2
  else
    echo "ci-doc-only: no green all-parts gate on ${head:0:12}: every part runs" >&2
  fi
  exit 0
}

if [[ "${1:-}" == --reuse ]]; then
  reuse_full "${2:-}" "${3:-}"
fi
if [[ "${1:-}" == --select ]]; then
  select_parts "${2:-}" "${3:-}"
fi
parts "${1:-}" "${2:-}"
