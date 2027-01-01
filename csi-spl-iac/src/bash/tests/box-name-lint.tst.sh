#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: box-name-lint.py (SPL-9201, spec 058 section 11) refuses a code
# line that decides by a box name, and do_check_dist_hygiene runs it.
#   1. RED: a comparison, a case pattern, an assigned value and a parameter
#      default, in shell, jq, awk, Go and Python: one hit each, file:line named
#   2. not a hit: a comment, prose in a message, a longer word, a test file,
#      a line marked box-name-ok (the deb package type of box-pkg-drift)
#   3. the ratchet: a baselined hit passes, one more fails, a row that is too
#      high or names no file fails
#   4. a box id of the private overlay is refused too, and never printed
#   5. no baseline or no names row: exit 2, never a pass
#   6. this tree is clean, and a planted line in a copy of it is found
#   7. do_check_dist_hygiene fails on such a line
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
LINT="$TEST_DIR/../scripts/box-name-lint.py"
APP=$(cd "$TEST_DIR/../../../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export SPL_PRIVATE_CNF="$T/none.yaml"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

fresh() { rm -rf "$T/t"; mkdir -p "$T/t/src/tests"; printf 'names|sat deb\n' >"$T/t/.box-name-baseline.txt"; }
lint() { out="$(python3 "$LINT" "$T/t" 2>&1)"; rc=$?; }
line() { fresh; printf '%s\n' "$2" >"$T/t/src/$1"; lint; }
hit() { # <file> <line>
  line "$1" "$2"
  if [[ $rc -eq 1 && "$out" == *"src/$1:1 (1 found, 0 in the baseline)"* ]]; then pass "1. $1: $2"; else fail "1. $1: $2 (rc $rc: $out)"; fi
}
ok() { # <file> <line>
  line "$1" "$2"
  if [[ $rc -eq 0 && -z "$out" ]]; then pass "2. $1: $2"; else fail "2. $1: $2 (rc $rc: $out)"; fi
}

# shellcheck disable=SC2016 # the lines are literal code
{
  hit a.sh '  if [[ "$id" == sat ]]; then prefer=1; fi'
  hit a.sh '[ "$box" != "deb" ] && exit 0'
  hit a.sh '[[ "$tag" = sat ]]'
  hit a.sh '[[ sat == "$tag" ]] || [[ "sat" == "$tag" ]]'
  hit a.sh '  sat) port=1 ;;'
  hit a.sh '  sat|other) port=1 ;;'
  hit a.sh 'case "$b" in "deb") x=1 ;; esac'
  hit a.sh 'case "$b" in other | sat) x=1 ;; esac'
  hit a.sh 'box="${TO_BOX:-sat}"'
  hit a.sh 'BOX=sat ./run -a do_x # a comment after it'
  hit a.jq 'select(.box == "sat")'
  hit a.awk '$1 == "deb" { n++ }'
  hit a.go 'if box == "sat" {'
  hit a.go 'case "other", "sat":'
  hit a.py 'if box == "deb":'
  ok a.sh '# on sat the row was missing (n=1): if [[ "$id" == sat ]]'
  ok a.sh 'x=1 # [[ "$id" == sat ]]'
  ok a.sh 'echo "FATAL TO_BOX must be a box id (e.g. sat), got: $b"'
  ok a.sh '[[ "$id" == satellite || "$id" == sat-2 || "$d" == sat.example.com ]]'
  ok a.sh 'sat=0; (( now - sat >= 45 )) && [[ "$sat" == 1 ]]'
  ok a.go '// if box == "sat" the hub waits'
  ok a.go 'x := plural("sat", "sata")'
  ok a.sh 'k = ($1 == "deb") ? "apt" : $1  # box-name-ok: a package type'
  ok tests/a.sh '[[ "$id" == sat ]]'
  ok a.tst.sh '[[ "$id" == sat ]]'
  ok a_test.go 'if box == "sat" {'
}

fresh; printf 'src/a.sh|1\n' >>"$T/t/.box-name-baseline.txt"
printf 'b="${B:-sat}"\n' >"$T/t/src/a.sh"; lint
[[ $rc -eq 0 ]] && pass "3. a baselined hit passes" || fail "3. baselined (rc $rc: $out)"
printf 'c="${C:-sat}"\n' >>"$T/t/src/a.sh"; lint
[[ $rc -eq 1 && "$out" == *"src/a.sh:1, src/a.sh:2 (2 found, 1 in the baseline)"* ]] && pass "3. one more in the same file fails" || fail "3. grew (rc $rc: $out)"
printf 'b=1\n' >"$T/t/src/a.sh"; lint
[[ $rc -eq 1 && "$out" == *"lower its .box-name-baseline.txt row to 0"* ]] && pass "3. a row that is too high fails" || fail "3. stale (rc $rc: $out)"
rm "$T/t/src/a.sh"; lint
[[ $rc -eq 1 && "$out" == *"src/a.sh: no such file"* ]] && pass "3. a row of a deleted file fails" || fail "3. gone (rc $rc: $out)"

line a.sh '[[ "$id" == hidden-pc ]]'
[[ $rc -eq 0 ]] && pass "4. control: with no overlay the id is not known" || fail "4. control (rc $rc: $out)"
printf 'workspaces:\n  ws-hidden-01: foo\nboxes:\n  box-hidden-01: hidden-pc\nother:\n  box-hidden-02: foo\n' >"$T/priv.yaml"
out="$(SPL_PRIVATE_CNF="$T/priv.yaml" python3 "$LINT" "$T/t" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"src/a.sh:1"* && "$out" != *hidden-pc* ]] && pass "4. a box id of the overlay is refused, its name not printed" || fail "4. overlay (rc $rc: $out)"

fresh; rm "$T/t/.box-name-baseline.txt"; lint
[[ $rc -eq 2 && "$out" == *"proved nothing"* ]] && pass "5. no baseline: exit 2" || fail "5. no baseline (rc $rc: $out)"
fresh; printf 'src/a.sh|1\n' >"$T/t/.box-name-baseline.txt"; lint
[[ $rc -eq 2 && "$out" == *"no names row"* ]] && pass "5. no names row: exit 2" || fail "5. no names (rc $rc: $out)"

mkdir "$T/app"
git -C "$APP" ls-files -z -- .box-name-baseline.txt '*.sh' '*.jq' '*.awk' '*.go' '*.py' |
  (cd "$APP" && tar --null -T - -cf - 2>/dev/null) | tar -xf - -C "$T/app"
out="$(python3 "$LINT" "$T/app" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && pass "6. no code line of this tree decides by a box name (past the baseline)" || fail "6. this tree (rc $rc): $out"
f=csi-spl-orc/src/bash/run/spl-docs-box.func.sh
# shellcheck disable=SC2016 # literal code
printf '[[ "$id" == sat ]] && prefer=1\n' >>"$T/app/$f"
out="$(python3 "$LINT" "$T/app" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"$f:"* ]] && pass "6. RED control: the line planted in $f is found" || fail "6. planted (rc $rc): $out"

# 7. the gate, on a fixture checkout whose Sweep step passes
hyg() {
  bash -c 'do_log() { echo "$*"; }; source "$1"; HYGIENE_TREE="$2" HYGIENE_WORKFLOW="$3" do_check_dist_hygiene' _ \
    "$TEST_DIR/../run/check-dist-hygiene.func.sh" "$T/t" "$T/wf.yml" 2>&1
}
printf 'jobs:\n  distribution-hygiene:\n    steps:\n      - name: Sweep\n        run: |\n          allow_line=x\n          echo swept\n' >"$T/wf.yml"
fresh; echo 'x=1' >"$T/t/src/a.sh"; git -C "$T/t" init -q; git -C "$T/t" add .
out="$(hyg)"; rc=$?
[[ $rc -eq 0 && "$out" == *"ok - box names in code"* ]] && pass "7. do_check_dist_hygiene: a clean tree passes" || fail "7. clean (rc $rc: $out)"
# shellcheck disable=SC2016 # literal code
echo '[[ "$id" == sat ]] && x=2' >"$T/t/src/a.sh"
out="$(hyg)"; rc=$?
[[ $rc -ne 0 && "$out" == *"box-name: src/a.sh:1"* ]] && pass "7. do_check_dist_hygiene fails on a box name in code" || fail "7. red (rc $rc: $out)"
git -C "$T/t" rm -q --cached .box-name-baseline.txt
out="$(hyg)"; rc=$?
[[ $rc -eq 0 && "$out" == *"skip - box names in code"* ]] && pass "7. a tree with no baseline is not held to it, and says so" || fail "7. no baseline (rc $rc: $out)"

(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
