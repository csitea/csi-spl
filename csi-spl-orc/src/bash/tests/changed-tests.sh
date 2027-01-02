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
# 1.4, no-literal-paths 1.3, lease-conf-write 1.9; awk-no-intervals (SPL-8323)
# 1.3 s (n=3, load 8). Left to CI (too slow):
# run-loader-convention 17 s, desk-agent-ids 28 s, qto-private-index 12 s,
# check-qto-doc-drift 13 s, check-fleet-rules-drift 112 s (the pre-push
# hygiene part runs the drift check itself).
# A deleted *.tst.sh (a rename counts as its old path deleted) that
# orc-shard-weights.txt names selects orc-jobs-derivation.tst.sh, which fails
# on a stale name in that list (SPL-10402); one the list does not name is
# ignored.
# A test that reaches the changed file only through another file is NOT
# selected: CI and the default mode still run the whole suite.
# ORC_TEST_FN_SCOPE=1 (the pre-push fast tier) narrows a changed shared lib
# to the tests of its changed functions: FUNCTION SCOPE below (SPL-7959).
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
# THE CRATES (SPL-10288): CI's rust-suite builds and tests csi-spl-orc/src/rust;
# the orc tests that read a crate's files or run its binary have a row per
# crate below. Found by running every orc test under
#   strace -f -Y -y -e trace=open,openat,openat2     (kept: paths in src/rust)
# and by faults planted in all four crates. No row, on purpose: the always-run
# guards; check-fleet-rules-drift (as above); wd-go-gather, which only copies
# the tree; the tests whose go build runs `git status` for its version stamp.
# A crate, or a file in one, that no row covers is `full`, also when a test
# names its basename (main.rs, Cargo.toml). --ext-paths leaves these rows out:
# the gate's orc part has all of csi-spl-orc.
# THE BOX KEYS (SPL-10398): case 7 of spl-box-config-apply.tst.sh fails on a
# box.env key that src/bash/run or lib names and the schema does not have. A
# changed file there that names a key the base names nowhere there selects that
# test. The pattern is read from case 7 itself, so the two cannot drift apart.
#------------------------------------------------------------------------------
set -uo pipefail
ext=(
  "tf-030-import-existing-cloud-run.tst.sh csi-spl-iac/src/terraform/030-cloud-run-hub"
  "check-hub-image-regress.tst.sh csi-spl-iac/src/terraform/030-cloud-run-hub/04-cloud-run-service.tf"
  "tf-import-existing.tst.sh csi-spl-iac/src/terraform/040-cloud-sql-postgres"
)
for crate in spl-agent-hook spl-cmd-guard spl-orch-watch spl-run-path; do
  cfiles=(csi-spl-orc/src/rust/"$crate"/{src,parity,.cargo,Cargo.toml,Cargo.lock,rust-toolchain.toml,rustfmt.toml})
  for t in alert-priorities agy-login-forms install-box-crons; do ext+=("$t.tst.sh ${cfiles[*]}"); done
  case "$crate" in
    spl-cmd-guard) ext+=("spl-cmd-guard-mode.tst.sh ${cfiles[*]}" "force-push-guard.tst.sh ${cfiles[*]}" "force-push-guard-hook-impl.tst.sh ${cfiles[*]}") ;;
    spl-orch-watch) ext+=("spl-orch-watch.tst.sh ${cfiles[*]}") ;;
    spl-run-path) ext+=("run-path-bin.tst.sh ${cfiles[*]}") ;;
  esac
done
if [[ "${1:-}" == --ext-paths ]]; then
  for r in "${ext[@]}"; do read -r -a w <<<"$r"; printf '%s\n' "${w[@]:1}"; done | grep -v '^csi-spl-orc/' | sort -u
  exit 0
fi
dir=$(cd "$(dirname "$0")" && pwd)
base_ref="${ORC_TEST_BASE:-origin/master}"
always_default="require-cloud-env.tst.sh run-eager-files.tst.sh"
always_default+=" box-name-from-cnf.tst.sh func-name-unique.tst.sh no-legacy-id-default.tst.sh"
always_default+=" enc-dirs-untouched.tst.sh no-literal-paths.tst.sh lease-conf-write.tst.sh"
always_default+=" awk-no-intervals.tst.sh"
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
    git -C "$top" diff --name-only --no-renames "$base"   # a rename = its old path deleted + the new one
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

# FUNCTION SCOPE (ORC_TEST_FN_SCOPE=1, the pre-push fast tier only; SPL-7959):
# a shared lib such as spl-dispatch-lease.func.sh is named by every test that
# sources it (52 tests, 883 s for a one-function fix). With the switch, a
# changed shell source file whose change sits inside its functions selects
# only the tests that name a changed function or a caller of one in the same
# file (a caller of a caller too). It keeps the whole selection (basename,
# stem, every function) when the file is new or deleted, a line outside any
# function changed (comments and blank lines aside), only comments changed,
# a changed function has a name too short to key, or the scoped keys select
# no test. CI and run-all-tests.sh --changed without the switch are unchanged.
# fnblocks: "<name>\t<body>" per top-level function (newlines as \x01), then
# "\t<top-level code>" (no comment or blank lines); "?\t" when a body never
# closes (a parse it cannot trust).
fnblocks() {
  awk '
    function emit() { body[name] = body[name] "\001" buf; name = "" }
    name == "" && match($0, /^(function[ \t]+)?[A-Za-z_][A-Za-z0-9_:.-]*[ \t]*\(\)/) {
      n = substr($0, 1, RLENGTH); sub(/^function[ \t]+/, "", n); sub(/[ \t]*\(\)$/, "", n)
      name = n; buf = $0; order[++k] = n
      if ($0 ~ /[{(]/ && $0 ~ /[})][ \t;]*(#.*)?$/) emit()
      next
    }
    name != "" { buf = buf "\001" $0; if ($0 ~ /^[})]/) emit(); next }
    $0 !~ /^[ \t]*(#|$)/ { top = top "\001" $0 }
    END {
      if (name != "") { print "?\t"; exit }
      for (i = 1; i <= k; i++) if (!(order[i] in seen)) { seen[order[i]] = 1; print order[i] "\t" body[order[i]] }
      print "\t" top
    }'
}
# scoped_keys <repo path>: the changed functions and their callers in this
# file, one per line; prints nothing (keep the whole selection) when the
# change cannot be scoped to functions.
scoped_keys() {
  local f="$1" now old fn grown=1
  [[ "${ORC_TEST_FN_SCOPE:-}" == 1 && "$f" == *.sh && -f "$top/$f" ]] || return 0
  case "$(basename "$f")" in *.tst.sh|test-*.sh|*.proof.sh) return 0 ;; esac
  old=$(git -C "$top" show "$base:$f" 2>/dev/null | fnblocks) && [[ -n "$old" ]] || return 0
  now=$(fnblocks <"$top/$f")
  [[ "$old" != '?'$'\t'* && "$now" != '?'$'\t'* ]] || return 0
  [[ "$(grep -m1 '^'$'\t' <<<"$old")" == "$(grep -m1 '^'$'\t' <<<"$now")" ]] || return 0
  declare -A ch=()
  while IFS= read -r fn; do [[ -n "$fn" ]] && ch[$fn]=1; done < <(
    comm -3 <(grep -v '^'$'\t' <<<"$old" | sort) <(grep -v '^'$'\t' <<<"$now" | sort) | sed 's/^\t//' | cut -f1 | sort -u)
  (( ${#ch[@]} )) || return 0
  for fn in "${!ch[@]}"; do
    (( ${#fn} >= 5 )) && [[ "$fn" == *[_-]* && "$dispatcher_fns" != *" $fn "* ]] || return 0
  done
  while (( grown )); do
    grown=0
    while IFS=$'\t' read -r fn body; do
      [[ -n "$fn" && -z "${ch[$fn]:-}" ]] || continue
      for c in "${!ch[@]}"; do
        grep -qwF -- "$c" <<<"${body//$'\001'/$'\n'}" && { ch[$fn]=1; grown=1; break; }
      done
    done <<<"$(grep -v '^'$'\t' <<<"$now")"
  done
  printf '%s\n' "${!ch[@]}" | sort
}

# box_keys: the box.env key names in stdin, by the pattern of case 7
keys_t=spl-box-config-apply.tst.sh base_keys=""
box_keys() { grep -oE -- "$key_rx" | awk '{ print $2 }' | sort -u; }
if [[ -f "$dir/$keys_t" ]]; then
  key_rx=$(sed -nE "s/^.*grep -rhoE '([^']+)' .*$/\1/p" "$dir/$keys_t")
  [[ -n "$key_rx" ]] || full "no box.env key pattern in $keys_t"
  base_keys=$(git -C "$top" grep -hE -e "$key_rx" "$base" -- "${orc}src/bash/run" "${orc}lib" | box_keys)
fi

# a deleted or renamed test the weights list names leaves a stale line there,
# which this test fails on (SPL-10402)
weights_t="orc-jobs-derivation.tst.sh"
declare -A why=()
add() { [[ -n "${why[$1]:-}" ]] || why[$1]="$2"; }
kf=$(mktemp); trap 'rm -f "$kf"' EXIT
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  t="${f#"$tests_rel"}"
  [[ "$f" == "$orc"* && "$shared" == *" ${f#"$orc"} "* ]] && full "$f is shared by every action"
  if [[ "$f" == "$tests_rel"* && "$t" == *.tst.sh && "$t" != */* ]]; then
    if [[ -f "$dir/$t" ]]; then add "$t" "changed itself"
    elif [[ -f "$dir/$weights_t" ]] && awk -v t="$t" '$1 == t { f = 1 } END { exit !f }' "$dir/orc-shard-weights.txt" 2>/dev/null; then
      add "$weights_t" "deleted test $f is in orc-shard-weights.txt"
    else printf 'ignore\t%s\t%s\n' "$f" "deleted test"; fi
    continue
  fi
  if [[ -n "${key_rx:-}" && -f "$top/$f" && ( "$f" == "$orc"src/bash/run/* || "$f" == "$orc"lib/* ) ]]; then
    new=$(box_keys <"$top/$f" | grep -vxF -f <(echo "$base_keys") | paste -sd' ')
    [[ -z "$new" ]] || add "$keys_t" "$f names a new box.env key: $new"
  fi
  hits="" reason="names $f"
  scoped_keys "$f" >"$kf"
  if [[ -s "$kf" ]]; then
    hits=$(cd "$dir" && grep -lwF -f "$kf" -- *.tst.sh 2>/dev/null)
    reason="calls $(paste -sd, "$kf"), changed in $f"
  fi
  if [[ -z "$hits" ]]; then
    reason="names $f"
    keys "$f" | sort -u >"$kf"
    [[ -s "$kf" ]] && hits=$(cd "$dir" && grep -lwF -f "$kf" -- *.tst.sh 2>/dev/null)
  fi
  row=0
  for r in "${ext[@]}"; do
    read -r -a w <<<"$r"
    for p in "${w[@]:1}"; do
      [[ "$f" == "$p" || "$f" == "$p"/* ]] && [[ -f "$dir/${w[0]}" ]] && row=1 && hits+="${hits:+$'\n'}${w[0]}"
    done
  done
  [[ "$f" == "$orc"src/rust/* && "$f" != *.md ]] && (( ! row )) && full "no crate row for $f"
  if [[ -n "$hits" ]]; then
    while IFS= read -r t; do add "$t" "$reason"; done <<<"$hits"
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
