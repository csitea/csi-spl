#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the do_spl_review_go test is several files (SPL-9478); a change of
#          the action must still run all of them, in the land gate and in CI.
#          The parts are the *.tst.sh files that source spl-review-go.inc.sh.
#   1. there are at least 4 parts, spl-review-go.tst.sh among them, and each
#      has its own line in orc-shard-weights.txt
#   2. changed-tests.sh picks every part when spl-review-go.func.sh changes,
#      and when spl-review-go.inc.sh does
#   3. the pre-push fast tier (ORC_TEST_FN_SCOPE=1), which keeps only the
#      tests that name a changed function or a caller of it, picks every part
#      for a change inside _spl_review_go_open_w (in a throwaway repo)
#   4. CI's mapped plan (ci-orc-test-plan.sh --map) holds every part
#   5. no case is in two parts
#   Controls: a part that does not name the action is missed by 2 and 3.
#   That each file runs in exactly one CI part: ci-orc-test-plan.tst.sh case 7.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset ORC_TEST_ALWAYS ORC_TEST_FILES ORC_TEST_BASE ORC_TEST_FN_SCOPE
o=csi-spl-orc/src/bash
mapfile -t parts < <(cd "$TEST_DIR" && grep -lE '^source .*/spl-review-go\.inc\.sh"$' -- *.tst.sh)

# missed <file of picked names> [part...]: the parts that are not in it
missed() { local f="$1" p; shift; for p in "${@:-${parts[@]}}"; do grep -qxF "$p" "$f" || printf '%s ' "$p"; done; }
# all_in <label> <file of picked names>
all_in() {
  local m; m=$(missed "$2")
  [[ -z "$m" ]] && pass "$1: all ${#parts[@]} parts" || fail "$1 misses: $m"
}

# --- 1. the parts and their weights ---
(( ${#parts[@]} >= 4 )) && [[ " ${parts[*]} " == *" spl-review-go.tst.sh "* ]] && pass "1. ${#parts[@]} parts: ${parts[*]}" ||
  fail "1. the parts: '${parts[*]}'"
awk '$1 !~ /^[#*]/ { print $1 }' "$TEST_DIR/orc-shard-weights.txt" >"$T/weights"
all_in "1. orc-shard-weights.txt lists" "$T/weights"

# --- a throwaway repo: the action, its parts, the map ---
R="$T/repo"; mkdir -p "$R/$o/run" "$R/$o/tests"
cp "$PROJ_ROOT/src/bash/run/run.sh" "$PROJ_ROOT/src/bash/run/spl-review-go.func.sh" "$R/$o/run/"
cp "$TEST_DIR/changed-tests.sh" "$TEST_DIR/spl-review-go.inc.sh" "$R/$o/tests/"
for p in "${parts[@]}"; do cp "$TEST_DIR/$p" "$R/$o/tests/"; done
printf '#!/usr/bin/env bash\nsource "$TEST_DIR/a-lib.sh"\n' >"$R/$o/tests/zz-unnamed.tst.sh" # the control: names no key
G=(git -C "$R" -c user.name=t -c user.email=t@example.com)
git init -q -b master "$R" && "${G[@]}" add -A && "${G[@]}" commit -qm base
# picked <out> [VAR=value]...: the test files changed-tests.sh picks in that repo
picked() {
  local out="$1"; shift
  env ORC_TEST_BASE=master ORC_TEST_ALWAYS= "$@" bash "$R/$o/tests/changed-tests.sh" >"$out.raw"
  awk -F'\t' '$1 == "run" { print $2 }' "$out.raw" >"$out"
}

# --- 2. the map ---
picked "$T/p2" ORC_TEST_FILES="$o/run/spl-review-go.func.sh"
all_in "2. a changed spl-review-go.func.sh picks" "$T/p2"
picked "$T/p2i" ORC_TEST_FILES="$o/tests/spl-review-go.inc.sh"
all_in "2. a changed spl-review-go.inc.sh picks" "$T/p2i"
[[ -n "$(missed "$T/p2" zz-unnamed.tst.sh)" ]] && pass "CONTROL: a file that names neither the action nor its file is missed" ||
  fail "CONTROL: the unnamed file was picked: $(cat "$T/p2.raw")"

# --- 3. the fast tier: one changed function ---
sed -i 's/^_spl_review_go_open_w() {$/&\n  : changed/' "$R/$o/run/spl-review-go.func.sh"
"${G[@]}" diff --quiet && fail "3. fixture: _spl_review_go_open_w not found in the action"
picked "$T/p3" ORC_TEST_FN_SCOPE=1
grep -q 'calls .*_spl_review_go_open_w' "$T/p3.raw" || fail "3. the pick was not by function: $(head -c 300 "$T/p3.raw")"
all_in "3. the fast tier, one changed function, picks" "$T/p3"
[[ -n "$(missed "$T/p3" zz-unnamed.tst.sh)" ]] && pass "CONTROL: the fast tier misses the unnamed file" || fail "CONTROL: the fast tier picked the unnamed file"

# --- 4. CI's plan ---
bash "$PROJ_ROOT/src/bash/scripts/ci-orc-test-plan.sh" --map "$o/run/spl-review-go.func.sh" 2>/dev/null | cut -f2 | tr ' ' '\n' >"$T/p4"
all_in "4. CI's mapped plan for spl-review-go.func.sh holds" "$T/p4"

# --- 5. a case sits in one part ---
dup=$(cd "$TEST_DIR" && grep -hE '^# --- [0-9]+[a-z]?\. ' -- "${parts[@]}" | sort | uniq -d)
[[ -z "$dup" ]] && pass "5. no case is in two parts" || fail "5. in two parts: $dup"

echo "review-go-parts: ${fails} failure(s)"
[ "$fails" -eq 0 ]
