#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the plan of `run-all-tests.sh --changed` (doc
#          fleet-hot-commands-2026-10-07.md section 3.9): map the files this
#          tree changed since its merge-base with ORC_TEST_BASE (default
#          origin/master; committed, staged, unstaged and untracked) to the
#          *.tst.sh files next to this script. Not a test itself.
#
# A changed file selects every test that names it: its basename, its stem
# (basename without .func.sh / .inc.sh / .sh, at least 5 characters) or a
# shell function it defines now or defined at the base (so a renamed or
# deleted action still selects its old test). A .md file whose basename
# another tracked .md file also carries (spec.md, README.md, tasks.md) keys
# by its path only, never its basename: the repo path and each trailing part
# down to <parent dir>/<name> (a test reads a skill asset as
# .claude/skills/exit-clean/SKILL.md). A test that writes a fixture of that
# name does not read this doc (1,318 of 5,343 selections in a week of orc
# commits, p16-01). Only function names with a _ or - count: a one-word name
# such as start or flush reads as prose in every test. A changed *.tst.sh selects itself. The functions a TEST file
# defines (*.tst.sh, test-*.sh, *.proof.sh, anything under fixtures/) are
# stubs, not the real thing: they never key a selection (an iac test that
# stubs do_log once selected all 198 orc tests). Its basename and stem
# still do. A shared test library (test-lib.inc.sh, lib.inc.sh) defines
# real helpers, so its functions still count. A function the ./run
# dispatcher (src/bash/run/run.sh) defines, such as do_log, is the
# dispatcher's: another file that defines its own stand-in never keys on it
# (a relay script's local do_log selected 380 of 646 orc tests, SPL-5321).
# Prints tab-separated lines:
#   run<TAB><test file name><TAB><why>
#   ignore<TAB><repo path><TAB><why>
#   full<TAB><why>          (then nothing else: run the whole suite)
# It FAILS SAFE to `full`: no git tree, no merge-base, the ./run dispatcher
# changed, or a changed file under csi-spl-orc (not a .md) that no test
# names. A file outside csi-spl-orc that no orc test names is ignored, with
# its reason. So is a feature test file no test names
# (src/bash/features/<f>/tests/...): the pre-push part orc-features runs
# feature <f>'s tests, so it does not force `full` (a `full` plan runs no orc
# test before the push; 17 of 150 orc commits, SPL-5606).
# The always-run tests (ORC_TEST_ALWAYS, space separated) join any selection:
# require-cloud-env.tst.sh and run-eager-files.tst.sh (3 s), which measures
# the whole ./run index and so names no file a map could select it by, and
# the cheap whole-tree guards (SPL-7369): each scans every orc shell file and
# names none, so a NEW file never selects it. box-name-from-cnf.tst.sh met
# spl-work-window-lanes.func.sh only in CI, and wf 10 was red 6 h 40 min
# (2026-12-05, 9 runs). Kept under 2 s each (n=3, load ~60): box-name-from-cnf
# 0.6 s, func-name-unique 0.3, no-legacy-id-default 0.2, enc-dirs-untouched
# 1.4, no-literal-paths 1.3, lease-conf-write 1.9; awk-no-regex-interval
# (SPL-8000, scans every repo file that names awk) 2.1 s at load 13, n=3.
# Left to CI (too slow):
# run-loader-convention 17 s, desk-agent-ids 28 s, qto-private-index 12 s,
# check-qto-doc-drift 13 s, check-fleet-rules-drift 112 s (the pre-push
# hygiene part runs the drift check itself).
# A test that reaches the changed file only through another file is NOT
# selected: CI and the default mode still run the whole suite.
# ORC_TEST_FILES (repo paths, space or newline separated) replaces the git
# change set, e.g. to see what a past commit would have run.
# THE OUTSIDE MAP (ext, SPL-6198): an orc test that reads a path outside
# csi-spl-orc by a name no key carries (a terraform step dir, never a file
# name) has a row "<test> <path prefix>...". A changed file under a prefix
# selects the test. The pre-push gate selects its orc part for the same
# prefixes (`changed-tests.sh --ext-paths` prints them, one per line), so an
# iac-only push that changes step 030 runs tf-030-import-existing-cloud-run
# (wf 10 red twice, ad950c0e8 and 4baf28e8f). The mirror of the iac part's
# _PPX_MAP (csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh).
# The orc tests that read csi-spl-iac/src/terraform with no row:
#   tf-plan-ref.tst.sh             a fixture repo of its own (step 070-x-test)
#   check-fleet-rules-drift.tst.sh step names only; the pre-push hygiene part
#                                  runs the drift check on the real tree on
#                                  every push
#------------------------------------------------------------------------------
set -uo pipefail
ext=(
  "tf-030-import-existing-cloud-run.tst.sh csi-spl-iac/src/terraform/030-cloud-run-hub"
  "check-hub-image-regress.tst.sh csi-spl-iac/src/terraform/030-cloud-run-hub/04-cloud-run-service.tf"
  "tf-import-existing.tst.sh csi-spl-iac/src/terraform/040-cloud-sql-postgres"
)
if [[ "${1:-}" == --ext-paths ]]; then
  for r in "${ext[@]}"; do read -r -a w <<<"$r"; printf '%s\n' "${w[@]:1}"; done | sort -u
  exit 0
fi
dir=$(cd "$(dirname "$0")" && pwd)
base_ref="${ORC_TEST_BASE:-origin/master}"
always_default="require-cloud-env.tst.sh run-eager-files.tst.sh"
always_default+=" box-name-from-cnf.tst.sh func-name-unique.tst.sh no-legacy-id-default.tst.sh"
always_default+=" enc-dirs-untouched.tst.sh no-literal-paths.tst.sh lease-conf-write.tst.sh"
always_default+=" awk-no-regex-interval.tst.sh"
always="${ORC_TEST_ALWAYS-$always_default}"
# --always: that list, the one home CI's mapped plan (ci-orc-test-plan.sh) reads
[[ "${1:-}" == --always ]] && { echo "$always"; exit 0; }
# the action dispatcher every ./run -a test goes through: a change there is
# a change to every action
shared=' run src/bash/run/run.sh '

full() { printf 'full\t%s\n' "$1"; exit 0; }

top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || full "not a git tree"
tests_rel=$(git -C "$dir" rev-parse --show-prefix)   # <orc>/src/bash/tests/
orc="${tests_rel%src/bash/tests/}"                   # <orc>/
feat="${orc}src/bash/features/"                      # <orc>/src/bash/features/
base=$(git -C "$top" merge-base "$base_ref" HEAD 2>/dev/null) || full "no merge-base with $base_ref (git fetch origin master first)"

if [[ -n "${ORC_TEST_FILES:-}" ]]; then
  changed=$(tr ' ' '\n' <<<"$ORC_TEST_FILES" | sort -u)   # a given change set (repo paths)
else
  changed=$( {
    git -C "$top" diff --name-only "$base"
    git -C "$top" ls-files --others --exclude-standard
  } | sort -u)
fi

# defs: the shell function names defined in stdin, one per line
defs() { sed -nE 's/^[[:space:]]*(function[[:space:]]+)?([A-Za-z_][A-Za-z0-9_:.-]*)[[:space:]]*\(\).*$/\2/p'; }
dispatcher_fns=" $(defs 2>/dev/null <"$top/${orc}src/bash/run/run.sh" | tr '\n' ' ') "
# shared_md: the .md basenames more than one tracked file carries, read once
declare -A shared_md=()
while IFS= read -r b; do shared_md[$b]=1; done < <(
  git -C "$top" ls-files -- '*.md' | awk -F/ '{ n[$NF]++ } END { for (b in n) if (n[b] > 1) print b }')

# keys <repo path>: the names a test would use for this file, one per line
keys() {
  local f="$1" b stem
  b=$(basename "$f")
  if [[ "$b" == *.md && -n "${shared_md[$b]:-}" ]]; then
    echo "$f"; local p="$f"
    while [[ "$p" == */*/* ]]; do p="${p#*/}"; echo "$p"; done
    return 0
  fi
  (( ${#b} >= 5 )) && echo "$b"
  stem="${b%.func.sh}"; stem="${stem%.inc.sh}"; stem="${stem%.sh}"
  [[ "$stem" != "$b" ]] && (( ${#stem} >= 5 )) && echo "$stem"
  case "$b" in *.sh|*.bash|run) ;; *) return 0 ;; esac
  case "$b" in *.tst.sh|test-*.sh|*.proof.sh) return 0 ;; esac
  [[ "/$f" == */fixtures/* ]] && return 0
  { [[ -f "$top/$f" ]] && cat "$top/$f"; git -C "$top" show "$base:$f" 2>/dev/null; } \
    | defs | while read -r fn; do
        (( ${#fn} >= 5 )) && [[ "$fn" == *[_-]* && "$dispatcher_fns" != *" $fn "* ]] || continue
        echo "$fn"
      done
  return 0
}

declare -A why=()
add() { [[ -n "${why[$1]:-}" ]] || why[$1]="$2"; }
kf=$(mktemp); trap 'rm -f "$kf"' EXIT
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  t="${f#"$tests_rel"}"
  [[ "$f" == "$orc"* && "$shared" == *" ${f#"$orc"} "* ]] && full "$f is shared by every action"
  if [[ "$f" == "$tests_rel"* && "$t" == *.tst.sh && "$t" != */* ]]; then
    if [[ -f "$dir/$t" ]]; then add "$t" "changed itself"; else printf 'ignore\t%s\t%s\n' "$f" "deleted test"; fi
    continue
  fi
  keys "$f" | sort -u >"$kf"
  hits=""
  [[ -s "$kf" ]] && hits=$(cd "$dir" && grep -lwF -f "$kf" -- *.tst.sh 2>/dev/null)
  for r in "${ext[@]}"; do
    read -r -a w <<<"$r"
    for p in "${w[@]:1}"; do
      [[ "$f" == "$p" || "$f" == "$p"/* ]] && [[ -f "$dir/${w[0]}" ]] && hits+="${hits:+$'\n'}${w[0]}"
    done
  done
  if [[ -n "$hits" ]]; then
    while IFS= read -r t; do add "$t" "names $f"; done <<<"$hits"
  elif [[ "$f" == *.md ]]; then
    printf 'ignore\t%s\t%s\n' "$f" "doc"
  elif [[ "$f" == "$feat"*/tests/* && "${f#"$feat"*/}" == tests/* ]]; then
    printf 'ignore\t%s\t%s\n' "$f" "feature test, run by the pre-push part orc-features"
  elif [[ "$f" == "$orc"* ]]; then
    full "no test names $f"
  else
    printf 'ignore\t%s\t%s\n' "$f" "outside ${orc%/}, no orc test names it"
  fi
done <<<"$changed"
for a in $always; do [[ -f "$dir/$a" ]] && add "$a" "always-run"; done
for t in "${!why[@]}"; do printf 'run\t%s\t%s\n' "$t" "${why[$t]}"; done | sort
