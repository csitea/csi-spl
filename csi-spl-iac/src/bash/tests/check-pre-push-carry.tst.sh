#!/usr/bin/env bash
# test-timeout: 300 -- 65 s and 87 s solo (n=1 each; the second: 90 s of CPU at load 16 on 16 cores); the 120 s default killed it once at load5 33
#------------------------------------------------------------------------------
# Purpose: the carried review verdict (SPL-9086): a land run (PRE_PUSH_REF=
#          master) re-uses the green orc / orc-features verdict of the review
#          run (PRE_PUSH_REF=review) of the same patch when master's new
#          commits touch none of that part's inputs, and runs the part as
#          before in every other case. STUB parts count their runs (pass iff
#          csi-spl-orc/flag says 'good'), so nothing heavy runs.
#     1. review PASS, then master moves on a disjoint orc file + a doc, the
#        lane rebases: the land run does not run orc (PASS-cached carry=)
#        CONTROL: PRE_PUSH_CARRY_PARTS= (the undo) -> orc runs
#        CONTROL: PRE_PUSH_REF=other -> orc runs
#     2. master's new commit touches a file of the change -> runs
#     3. master adds a test that names a changed file -> runs
#        ... or one that names a function the changed file defines -> runs
#     4. master changes a test helper (tests/*.inc.sh) -> runs
#     5. the lane's patch changed after the review (amended) -> runs
#        ... a commit added after the review (not covered) -> runs
#     6. a dirty working tree -> runs
#     7. a review fast record never stands in for a full land run -> runs
#     8. the gate's own code changed -> runs
#     9. a review FAIL writes no record -> the land run runs
#    10. PRE_PUSH_NO_CACHE=1 -> runs
#    11. orc-features: the same carry (feature file changed, disjoint master)
#        CONTROL: master changes a file directly under features/ -> runs
#    12. a carried part takes no gate slot and writes no part-cache line
#    13. a land train stack (lane B on lane A, each reviewed alone) carries
#        when the entries share no input; CONTROL: B also touches A's file
#    14. a failing git call in the disjoint check (the entry's files, the
#        other changes, the entry's names) -> runs, never "disjoint" (W1)
#    15. the entry's test names a function / a file master changed -> runs
#        (W2a); master changes an orc --ext-paths path -> runs
#    16. orc-features: master changes another file of the entry's
#        features/<f>/, or use-go-toolchain.sh -> runs (W2b)
#    17. the entry's lib (not a test) sources a file master changed, or
#        calls a function master's changed file defines -> runs (TESTS W1)
#    18. master changes ONLY a file outside the part's paths that the entry
#        sources or calls a function of -> runs (round 3 W1); CONTROL: an
#        outside file the entry does not name -> still carried
#------------------------------------------------------------------------------
set -uo pipefail
unset PRE_PUSH_NO_CACHE PRE_PUSH_MODE PRE_PUSH_SKIP_PASSED PRE_PUSH_ONLY PRE_PUSH_LINT PRE_PUSH_LINT_ONLY PRE_PUSH_CROSS PRE_PUSH_E2E PRE_PUSH_FEATURES 2>/dev/null || true
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset PRE_PUSH_REF PRE_PUSH_REVIEW_PARTS PRE_PUSH_CARRY PRE_PUSH_CARRY_PARTS PRE_PUSH_TIER 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
RUN_DIR=$(cd "$TEST_DIR/../run" && pwd)

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT

# A private copy of the gate's code, so case 8 can change it.
GD="$ROOT/gate"; mkdir -p "$GD"
cp "$RUN_DIR"/check-pre-push*.func.sh "$RUN_DIR/check-release-note.func.sh" "$GD/"
FUNC="$GD/check-pre-push.func.sh"
R="$ROOT/repo"; LOG="$ROOT/pp.log"; CACHE="$ROOT/parts.green"; RUNS="$ROOT/runs"
O=csi-spl-orc/src/bash

# A fresh repo: trunk holds an orc lib, its test, a helper, a feature; the lane
# changes the lib (case 11: the feature's script).
fresh() {  # [lib|feat]
  rm -rf "$R" "$CACHE" "$CACHE.carry"; : >"$RUNS"
  git init -q -b trunk "$R"
  mkdir -p "$R/$O/run" "$R/$O/tests" "$R/$O/features/f1/tests" "$R/$O/features/f1/scripts" "$R/csi-spl-doc"
  printf 'good\n' >"$R/csi-spl-orc/flag"
  printf 'spl_carry_lib_fn() {\n  echo one\n}\n\n\n\n\nspl_carry_lib_two() {\n  echo two\n}\n' >"$R/$O/run/carry-lib.func.sh"
  printf 'echo carry-lib.func.sh\n' >"$R/$O/tests/carry-lib.tst.sh"
  printf 'echo other\n' >"$R/$O/run/carry-other.sh"
  printf 'wait_x() { :; }\n' >"$R/$O/tests/helper.inc.sh"
  printf 'echo f1\n' >"$R/$O/features/f1/scripts/f1-tool.sh"
  printf 'echo f1-tool.sh\n' >"$R/$O/features/f1/tests/test-f1.sh"
  printf 'f1\n' >"$R/$O/features/ci-serial.txt"
  printf 'doc\n' >"$R/csi-spl-doc/a.md"
  git -C "$R" add -A; git -C "$R" commit -qm seed; git -C "$R" checkout -q -b lane
  if [ "${1:-lib}" = feat ]; then echo 'echo f1b' >>"$R/$O/features/f1/scripts/f1-tool.sh"
  else sed -i 's/echo one/echo ONE/' "$R/$O/run/carry-lib.func.sh"; fi
  git -C "$R" add -A; git -C "$R" commit -qm "lane: change"
}
# A trunk commit, then the lane rebased onto it (as the land does).
trunk() {  # <path> <line>
  git -C "$R" checkout -q trunk
  mkdir -p "$(dirname "$R/$1")"; printf '%s\n' "$2" >>"$R/$1"
  git -C "$R" add -A; git -C "$R" commit -qm "trunk: $1"
  git -C "$R" checkout -q lane; git -C "$R" rebase -q trunk >/dev/null 2>&1 || fail "rebase onto trunk ($1)"
}

# One gate run in a fresh shell (as ./run does). Stubs: orc and orc-features
# count runs and pass iff the flag is good; no lint parts, no tool preflight,
# no gate slot.
gate() {  # [env...] -> rc; this run's verdict lines in $LOG
  : >"$LOG"
  ( env PRE_PUSH_SLOT_PARTS= SPL_GATE_SLOTS=0 "$@" PRE_PUSH_TREE="$R" PRE_PUSH_BASE=trunk PRE_PUSH_LOG="$LOG" \
      PRE_PUSH_CACHE="$CACHE" PRE_PUSH_PASS="$ROOT/tree.pass" PRE_PUSH_EXTRA_PATH='' RUNS="$RUNS" \
      bash -c '. "$0"
        do_log() { :; }
        do_check_dist_hygiene() { :; }
        _pp_missing_tools() { :; }; _ppl_plan() { _PPL_SELECTED=""; }; _ppl_typos() { :; }; _pp_release_note() { :; }
        _pp_part_orc() { echo orc >>"$RUNS"; grep -q good "$1/csi-spl-orc/flag"; }
        _pp_part_orc_features() { echo orc-features >>"$RUNS"; grep -q good "$1/csi-spl-orc/flag"; }
        # case 14: CARRY_GIT_FAIL=diff|log|keys makes the carry check'"'"'s git calls fail
        git() {
          local a="$*"
          case "${CARRY_GIT_FAIL:-}" in
            diff) [[ "$a" == *"diff --name-only --no-renames"* && "$a" != *...* ]] && return 128 ;;
            log)  [[ "$a" == *"log --no-merges --format= --name-only"* ]] && return 128 ;;
            keys) [[ "$a" == *"diff --name-only --no-renames"* && "$a" != *...* && "$a" != *" -- "* ]] && return 128 ;;
          esac
          command git "$@"
        }
        do_check_pre_push' "$FUNC" ) >/dev/null 2>&1
}
review() { gate PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS="hygiene orc orc-features"; }
land() { gate PRE_PUSH_REF=master "$@"; }
runs() { grep -cx "${1:-orc}" "$RUNS" 2>/dev/null; }
verdict() { awk -v p=orc '$3 == "PART" && $4 == p { print $5; exit }' "$LOG"; }
carried() { grep -qE " PART ${1:-orc} PASS-cached 0s .* carry=[0-9a-f]{12} base=[0-9a-f]{12}" "$LOG" && echo yes || echo no; }

# 1. the carry, and its controls
fresh; review; eq "1. review run passes" 0 "$?"
eq "1. ... ran orc once" 1 "$(runs)"
eq "1. ... and wrote one carry record beside the part cache" 1 "$(grep -c '^v1 orc ' "$CACHE.carry" 2>/dev/null)"
trunk "$O/run/carry-other.sh" "echo other2"; trunk csi-spl-doc/a.md more
: >"$RUNS"; land; eq "1. land run on the rebased tree passes" 0 "$?"
eq "1. ... without running orc" 0 "$(runs)"
eq "1. ... logged PASS-cached carry=<review head> base=<its base>" yes "$(carried)"
fresh; review; trunk "$O/run/carry-other.sh" "echo other2"; trunk csi-spl-doc/a.md more
: >"$RUNS"; land PRE_PUSH_CARRY_PARTS=; eq "1. CONTROL: PRE_PUSH_CARRY_PARTS= -> orc runs" 1 "$(runs)"
eq "1. CONTROL: ... logged PASS" PASS "$(verdict)"
fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
: >"$RUNS"; gate PRE_PUSH_REF=other; eq "1. CONTROL: PRE_PUSH_REF=other -> orc runs" 1 "$(runs)"

# 2. master touches a file of the change (another line: the rebase is clean)
fresh; review; trunk "$O/run/carry-lib.func.sh" "# trunk line"
: >"$RUNS"; land; eq "2. master's new commit touches a changed file -> orc runs" 1 "$(runs)"
eq "2. ... not carried" no "$(carried)"

# 3. master adds a test that names the changed file, or a function it defines
fresh; review; trunk "$O/tests/carry-new.tst.sh" "bash ../run/carry-lib.func.sh"
: >"$RUNS"; land; eq "3. master adds a test naming the changed file -> orc runs" 1 "$(runs)"
fresh; review; trunk "$O/tests/carry-fn.tst.sh" "spl_carry_lib_two"
: >"$RUNS"; land; eq "3. master adds a test naming a function the changed file defines -> orc runs" 1 "$(runs)"

# 4. master changes a test helper
fresh; review; trunk "$O/tests/helper.inc.sh" "wait_y() { :; }"
: >"$RUNS"; land; eq "4. master changes tests/helper.inc.sh -> orc runs" 1 "$(runs)"

# 5. another patch after the review
fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
sed -i 's/echo two/echo TWO/' "$R/$O/run/carry-lib.func.sh"; git -C "$R" commit -qa --amend --no-edit
: >"$RUNS"; land; eq "5. the patch changed after the review -> orc runs" 1 "$(runs)"

fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
echo 'echo three' >>"$R/$O/run/carry-other.sh"; git -C "$R" commit -qam "lane: one more"
: >"$RUNS"; land; eq "5. a commit added after the review (not covered by a record) -> orc runs" 1 "$(runs)"

# 6. a dirty working tree
fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
echo dirt >>"$R/csi-spl-doc/a.md"
: >"$RUNS"; land; eq "6. a dirty working tree -> orc runs" 1 "$(runs)"

# 7. fast record, full land
fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
: >"$RUNS"; land PRE_PUSH_TIER=full; eq "7. a fast review record never carries onto a full land run" 1 "$(runs)"

# 8. the gate's code changed
fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
cp "$FUNC" "$ROOT/func.keep"; echo '# a gate change' >>"$FUNC"
: >"$RUNS"; land; eq "8. the gate's code changed -> orc runs" 1 "$(runs)"
cp "$ROOT/func.keep" "$FUNC"

# 9. a review FAIL
fresh; echo bad >"$R/csi-spl-orc/flag"; git -C "$R" commit -qam "lane: break"
review; eq "9. review run fails" 1 "$?"
eq "9. ... and writes no carry record" 0 "$(grep -c '^v1 ' "$CACHE.carry" 2>/dev/null || echo 0)"
echo good >"$R/csi-spl-orc/flag"; git -C "$R" commit -qam "lane: fix"
trunk "$O/run/carry-other.sh" "echo other2"
: >"$RUNS"; land; eq "9. ... so the land run runs orc" 1 "$(runs)"

# 10. PRE_PUSH_NO_CACHE=1
fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
: >"$RUNS"; land PRE_PUSH_NO_CACHE=1; eq "10. PRE_PUSH_NO_CACHE=1 -> orc runs" 1 "$(runs)"

# 11. orc-features
fresh feat; review; eq "11. review run (a feature change) ran orc-features" 1 "$(runs orc-features)"
trunk "$O/run/carry-other.sh" "echo other2"
: >"$RUNS"; land; eq "11. land run on the rebased tree does not run orc-features" 0 "$(runs orc-features)"
eq "11. ... logged PASS-cached carry=" yes "$(carried orc-features)"
fresh feat; review; trunk "$O/features/ci-serial.txt" "f2"
: >"$RUNS"; land; eq "11. CONTROL: master changes a file directly under features/ -> orc-features runs" 1 "$(runs orc-features)"

# 12. a carried part takes no slot and writes no part-cache line (only a run
#     vouches for content): the carried land writes one line fewer than the
#     same land with the carry off
fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
n0="$(wc -l <"$CACHE")"
: >"$RUNS"; land PRE_PUSH_SLOT_PARTS="orc orc-features" SPL_GATE_SLOTS=1 SPL_GATE_SLOT_DIR="$ROOT/slots"
d1=$(( $(wc -l <"$CACHE") - n0 ))
eq "12. carried under a 1-slot box: orc does not run" 0 "$(runs)"
eq "12. ... no slot-wait on its line" no "$(grep -q ' PART orc .*slot-wait=' "$LOG" && echo yes || echo no)"
fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
n0="$(wc -l <"$CACHE")"; land PRE_PUSH_CARRY_PARTS=
d2=$(( $(wc -l <"$CACHE") - n0 ))
eq "12. ... and no part-cache line for orc (carried run adds one line fewer than a run)" "$((d1 + 1))" "$d2"

# 13. a land train stack: lane A (the lib) and lane B (a new orc script),
#     each reviewed on its own base; B is rebased onto A, the stack onto trunk
stack() {  # <B's file> -> rc of the land run on the stack
  fresh; review
  git -C "$R" checkout -q -b laneb trunk
  printf 'echo b\n' >>"$R/$1"; git -C "$R" add -A; git -C "$R" commit -qm "laneb: change"
  review
  trunk "$O/run/carry-other.sh" "echo other2"
  git -C "$R" checkout -q laneb; git -C "$R" rebase -q lane >/dev/null 2>&1 || fail "13. rebase B onto A"
  : >"$RUNS"; land
}
stack "$O/run/carry-b.sh"; eq "13. a stack of two reviewed lanes passes" 0 "$?"
eq "13. ... without running orc" 0 "$(runs)"
eq "13. ... logged carry=<A head>,<B head>" yes "$(grep -qE ' PART orc PASS-cached 0s .* carry=[0-9a-f]{12},[0-9a-f]{12} ' "$LOG" && echo yes || echo no)"
stack "$O/run/carry-lib.func.sh"; eq "13. CONTROL: B also touches A's file -> orc runs" 1 "$(runs)"

# 14. a failing git call never reads as "disjoint" (W1); the same land with
#     git working carries (case 1), so each run here is red without the fix
for m in diff log keys; do
  fresh; review; trunk "$O/run/carry-other.sh" "echo other2"
  : >"$RUNS"; land CARRY_GIT_FAIL=$m; eq "14. git fails in the carry check ($m) -> orc runs" 1 "$(runs)"
  eq "14. ... not carried ($m)" no "$(carried)"
done

# 15. the entry's test reads what master changed (W2a): the lane changes a
#     test to call a function / name a file; master changes that file only
lane_test() {  # <line the lane's test gains>
  fresh; printf '%s\n' "$1" >>"$R/$O/tests/carry-lib.tst.sh"
  git -C "$R" commit -qam "lane: test"; review
}
lane_test "spl_carry_other_fn"; trunk "$O/run/carry-other.sh" "spl_carry_other_fn() { :; }"
: >"$RUNS"; land; eq "15. the entry's test calls a function master changed -> orc runs" 1 "$(runs)"
lane_test "bash ../run/carry-other.sh"; trunk "$O/run/carry-other.sh" "echo other2"
: >"$RUNS"; land; eq "15. the entry's test names a file master changed -> orc runs" 1 "$(runs)"
# ... an orc --ext-paths path (the map's outside paths) changed on master
fresh; printf '#!/usr/bin/env bash\n[ "${1:-}" = --ext-paths ] && echo csi-spl-iac/tf/030\n' >"$R/$O/tests/changed-tests.sh"
git -C "$R" add -A; git -C "$R" commit -qm "lane: map"; review
trunk "csi-spl-iac/tf/030/main.tf" "# x"
: >"$RUNS"; land; eq "15. master changes an orc --ext-paths path -> orc runs" 1 "$(runs)"

# 16. orc-features (W2b): another file of the entry's feature dir, or the go toolchain
fresh feat; review; trunk "$O/features/f1/scripts/f1-other.sh" "echo other"
: >"$RUNS"; land; eq "16. master changes another file of features/f1/ -> orc-features runs" 1 "$(runs orc-features)"
fresh feat; review; trunk "csi-spl-api/src/bash/use-go-toolchain.sh" "# go"
: >"$RUNS"; land; eq "16. master changes use-go-toolchain.sh -> orc-features runs" 1 "$(runs orc-features)"
fresh feat; review; trunk "$O/features/f2/scripts/f2.sh" "echo f2"
: >"$RUNS"; land; eq "16. CONTROL: master changes another feature (f2) -> orc-features still carried" yes "$(carried orc-features)"

# 17. a NON-test file of the entry reads what master changed (TESTS half W1,
#     c-091's probe PA): the lane's lib sources carry-other.sh, or calls a
#     function carry-other.sh defines; master changes only carry-other.sh
lane_lib() {  # <line the lane's lib gains>
  fresh; printf '%s\n' "$1" >>"$R/$O/run/carry-lib.func.sh"
  git -C "$R" commit -qam "lane: lib"; review
}
lane_lib '. "$(dirname "${BASH_SOURCE[0]}")/carry-other.sh"'; trunk "$O/run/carry-other.sh" "echo other2"
: >"$RUNS"; land; eq "17. the entry's lib sources a file master changed -> orc runs" 1 "$(runs)"
eq "17. ... not carried" no "$(carried)"
lane_lib 'spl_carry_lib_three() { spl_carry_other_fn; }'; trunk "$O/run/carry-other.sh" "spl_carry_other_fn() { :; }"
: >"$RUNS"; land; eq "17. the entry's lib calls a function master's changed file defines -> orc runs" 1 "$(runs)"

# 18. the reverse check runs also when master changes nothing under the
#     part's paths (round 3 W1): carry-shared.sh lives outside csi-spl-orc/.
#     The orc inputs are then byte-equal, so the plain part cache (keyed on
#     them) would answer first: drop it, the carry record alone decides.
X=csi-spl-iac/lib/bash/funcs/carry-shared.sh
lane_ext() {  # <line the lane's lib gains>
  fresh; trunk "$X" "spl_carry_shared_fn() { :; }"
  printf '%s\n' "$1" >>"$R/$O/run/carry-lib.func.sh"
  git -C "$R" commit -qam "lane: lib"; review
}
lane_ext '. "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-iac/lib/bash/funcs/carry-shared.sh"'; trunk "$X" "# x"
rm -f "$CACHE"; : >"$RUNS"; land; eq "18. master changes only an outside file the entry's lib sources -> orc runs" 1 "$(runs)"
eq "18. ... not carried" no "$(carried)"
lane_ext 'spl_carry_lib_three() { spl_carry_shared_fn; }'; trunk "$X" "# x"
rm -f "$CACHE"; : >"$RUNS"; land; eq "18. master changes only an outside file whose function the entry's lib calls -> orc runs" 1 "$(runs)"
lane_ext 'spl_carry_lib_three() { :; }'; trunk "csi-spl-iac/lib/bash/funcs/carry-unnamed.sh" "# y"
rm -f "$CACHE"; : >"$RUNS"; land; eq "18. CONTROL: master changes only an outside file the entry does not name -> orc carried" 0 "$(runs)"
eq "18. CONTROL: ... logged carry=" yes "$(carried)"

echo "-- check-pre-push-carry.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
