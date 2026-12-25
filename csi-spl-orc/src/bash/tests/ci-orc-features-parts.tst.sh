#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: wf 10's job orc-features runs the feature tests in parts (SPL-9493):
#          csi-spl-orc/src/bash/features/run-ci-tests.sh FEATURE_TEST_SHARD=k/m
#          packs every features/*/tests/test-*.sh longest first by
#          features/ci-weights.txt.
#   1. wf 10: orc-features is a matrix of parts 1..m, its name carries
#      "<part>/m" and its run-ci-tests.sh step sets FEATURE_TEST_SHARD to it.
#   2. the real runner and weights, one stub per feature test file of this
#      tree (a stub for every test-*.sh and perf-*.sh, the real ci-serial.txt
#      and ci-skip.txt): every file runs in exactly one of the m parts, and
#      the perf files run in part 1 only.
#   3. the pack balances: no part weighs more than the lightest part plus
#      the heaviest single file.
#   4. a bad FEATURE_TEST_SHARD (0/2, 3/2, x) exits 2.
#   Controls: a run of parts 1..m-1 only, and a part list with one part
#   twice, each fail the check of 2.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
ORC=$(cd "$TEST_DIR/../../.." && pwd)
TOP=$(cd "$ORC/.." && pwd)
FEAT="$ORC/src/bash/features"
W10="$TOP/.github/workflows/10_ci-quality.yml"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# --- 1. the wf 10 matrix ------------------------------------------------------
parts=$(yq -o=json -I=0 '.jobs.orc-features.strategy.matrix.part' "$W10" | tr -d '[]' | tr , ' ')
m=$(wc -w <<<"$parts")
name=$(yq '.jobs.orc-features.name' "$W10")
env=$(yq '.jobs.orc-features.steps[] | select(.name == "run-ci-tests.sh") | .env.FEATURE_TEST_SHARD' "$W10")
want_parts=$(seq -s ' ' 1 "$m")
if (( m >= 2 )) && [[ "$parts" == "$want_parts" && "$name" == *' ${{ matrix.part }}/'"$m" \
      && "$env" == '${{ matrix.part }}/'"$m" ]]; then
  pass "1. wf 10 orc-features runs parts $parts of $m, named and set by matrix.part"
else
  fail "1. the wf 10 matrix" "parts '$parts', name '$name', FEATURE_TEST_SHARD '$env'"
fi
(( m >= 2 )) || { echo "-- ci-orc-features-parts.tst.sh: $((fails)) failed"; exit 1; }

# --- 2. every file in exactly one part ---------------------------------------
# A copy of the features dir with a stub per test file: the real runner,
# weights and lists; a stub tmux (the runner only checks it is on PATH).
S="$T/features"; mkdir -p "$S" "$T/bin"
cp "$FEAT/run-ci-tests.sh" "$FEAT/ci-weights.txt" "$S/"
for l in ci-skip.txt ci-serial.txt; do [[ -f "$FEAT/$l" ]] && cp "$FEAT/$l" "$S/"; done
for t in "$FEAT"/*/tests/test-*.sh "$FEAT"/*/tests/perf-*.sh; do
  [[ -f "$t" ]] || continue
  d="$S/$(basename "$(dirname "$(dirname "$t")")")/tests"; mkdir -p "$d"
  echo : >"$d/${t##*/}"
done
printf '#!/bin/sh\nexit 0\n' >"$T/bin/tmux"; chmod +x "$T/bin/tmux"
for k in $parts; do
  PATH="$T/bin:$PATH" FEATURE_TEST_SHARD="$k/$m" FEATURE_TEST_JOBS=4 bash "$S/run-ci-tests.sh" >"$T/out$k" 2>&1 \
    || fail "2. part $k/$m exits non-zero" "$(tail -3 "$T/out$k")"
done
ran() { local k; for k in $1; do sed -n 's/^=== \([a-z0-9-]*\/test-[^ ]*\.sh\)$/\1/p' "$T/out$k"; done | sort; }
skipped=$(sed -n 's/^=== skipped by name: \([^ ]*\) .*/\1/p' "$T/out1" | sort)
(cd "$S" && printf '%s\n' */tests/test-*.sh | sed 's#/tests/#/#') | sort | comm -23 - <(echo "$skipped") >"$T/want"
ran "$parts" >"$T/got"
weights=$(sed -n 's/^=== part \([0-9]*\/[0-9]*\): .* weight \([0-9]*\) of.*/\1 \2 s/p' "$T"/out* | paste -sd, -)
cmp -s "$T/want" "$T/got" && pass "2. each of the $(wc -l <"$T/want") feature test files runs in exactly one part ($weights)" \
  || fail "2. a file in no part or in two" "$(diff "$T/want" "$T/got" | sed -n 1,5p)"
nperf=$(ls "$S"/*/tests/perf-*.sh 2>/dev/null | wc -l)
p1=$(grep -c '^=== perf, reported' "$T/out1")
pn=$(cat "$T"/out* | grep -c '^=== perf, reported')
(( p1 == nperf && pn == nperf )) && pass "2. the $nperf perf file(s) run in part 1 only" \
  || fail "2. perf files" "want $nperf in part 1 and in all, got $p1 and $pn"

# Controls: the same check must catch a missing part and a part run twice.
ran "${parts% *}" >"$T/short"
cmp -s "$T/want" "$T/short" && fail "CONTROL: parts without $m/$m still cover every file" \
  || pass "CONTROL: without part $m/$m, $(comm -23 "$T/want" "$T/short" | wc -l) files run nowhere (caught above)"
ran "$parts 1" >"$T/twice"
cmp -s "$T/want" "$T/twice" && fail "CONTROL: part 1 run twice reads as each file once" \
  || pass "CONTROL: part 1 run twice, $(( $(wc -l <"$T/twice") - $(wc -l <"$T/want") )) files run twice (caught above)"

# --- 3. the pack balances -----------------------------------------------------
read -r lo hi < <(sed -n 's/^=== part [0-9]*\/[0-9]*: .* weight \([0-9]*\) of.*/\1/p' "$T"/out* | sort -n | sed -n '1p;$p' | paste -sd' ')
top=$(awk '!/^#/ && NF==2 && $1!="*"{print $2}' "$S/ci-weights.txt" | sort -n | tail -1)
(( hi <= lo + top )) && pass "3. the heaviest part ($hi s) is within one file ($top s) of the lightest ($lo s)" \
  || fail "3. the pack is unbalanced" "parts $lo..$hi s, heaviest file $top s"

# --- 4. a bad part is refused -------------------------------------------------
for bad in 0/2 3/2 x; do
  PATH="$T/bin:$PATH" FEATURE_TEST_SHARD="$bad" bash "$S/run-ci-tests.sh" >"$T/bad" 2>&1; rc=$?
  (( rc == 2 )) && grep -q 'FEATURE_TEST_SHARD must be' "$T/bad" && pass "4. FEATURE_TEST_SHARD=$bad exits 2" \
    || fail "4. FEATURE_TEST_SHARD=$bad" "rc $rc: $(tail -1 "$T/bad")"
done

echo "-- ci-orc-features-parts.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
