#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the Python clean-code gate (r19-06, SPL-7625), the twin of
#          bash-cleancode.tst.sh: the developer guide's 2.2.1 cap of 75 lines
#          per function, over every tracked *.py outside tests/, .specify/
#          (the vendored spec-kit scaffold) and csi-spl-doc/. One python3 ast
#          walk measures each def (end_lineno - lineno + 1, nested defs and
#          methods too, named by their qualified name).
#          A function longer than MAX_LINES fails unless LONG lists it. LONG is
#          what was over the limit when the gate landed and may only shrink:
#          split a function and delete its line; a NEW long function fails.
#          Each LONG entry carries a ceiling (its length on that date): a
#          listed function that grows past it fails too. Lower a ceiling when
#          the function shrinks (the NOTE says so).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
APP_ROOT=$(cd "$TEST_DIR/../../../.." && pwd)
MAX_LINES=75

# <file> <qualified function> <ceiling>: the ceiling is the function's length
# on 2026-12-09 (afdce0d49e, plan refactor-round-19 F5). The list may only
# shrink: split a function into named steps and delete its line.
LONG="
  csi-spl-iac/src/bash/scripts/sa-usage-report.py main 97
  csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-identity.py cmd_restore_plan 169
  csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-identity.py facts 90
  csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-identity.py main 79
  csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-identity.py merge 91
  csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-mcp-probe.py main 154
  csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-mirror.py post_one 132
  csi-spl-orc/src/bash/run/check-qto-doc-drift.py main 93
  csi-spl-orc/src/bash/run/spl-doctree-wiki-map.py rows 86
  csi-spl-orc/src/bash/scripts/delivery-probe.py main 102
  csi-spl-orc/src/bash/scripts/desk-probe.py main 264
  csi-spl-orc/src/bash/scripts/invite-e2e.py agent_answers 107
  csi-spl-orc/src/bash/scripts/issue-epic-backfill.py plan 78
  csi-spl-orc/src/bash/scripts/issue-epic-close-probe.py main 120
  csi-spl-orc/src/bash/scripts/lang-review-gct.py main 85
  csi-spl-orc/src/bash/scripts/latency-probe.py main 101
  csi-spl-orc/src/bash/scripts/m3-e2e.py FakeHubHandler.handle 81
  csi-spl-orc/src/bash/scripts/m3-e2e.py run 713
  csi-spl-orc/src/bash/scripts/move-notice-probe.py main 83
  csi-spl-orc/src/bash/scripts/msg-edit-probe.py main 208
  csi-spl-orc/src/bash/scripts/perf-budget.py live_report 97
  csi-spl-orc/src/bash/scripts/spec-import-issues.py main 111
  csi-spl-orc/src/bash/scripts/spec-import-issues.py reconcile 173
  csi-spl-orc/src/bash/scripts/spec-tasks-reconcile.py reconcile 78
  csi-spl-orc/src/bash/scripts/vendor-terms-check.py main 151
"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

# measure <root> <rel-file>... -> "<lines> <rel-file> <qualname>" per def, from
# ONE python3 process. A file that does not parse prints "PARSE <rel-file>":
# a file the walk cannot read is a failure, never a skip.
measure() {
  local root=$1; shift
  (( $# )) || return 0
  python3 -I - "$root" "$@" <<'PY'
import ast, os, sys
root = sys.argv[1]
def walk(node, prefix, rel):
    for ch in ast.iter_child_nodes(node):
        if isinstance(ch, (ast.FunctionDef, ast.AsyncFunctionDef)):
            q = prefix + ch.name
            print(ch.end_lineno - ch.lineno + 1, rel, q)
            walk(ch, q + ".", rel)
        elif isinstance(ch, ast.ClassDef):
            walk(ch, prefix + ch.name + ".", rel)
        else:
            walk(ch, prefix, rel)
for rel in sys.argv[2:]:
    try:
        with open(os.path.join(root, rel), encoding="utf-8") as fh:
            tree = ast.parse(fh.read(), rel)
    except (OSError, SyntaxError, ValueError, UnicodeDecodeError):
        print("PARSE", rel)
        continue
    walk(tree, "", rel)
PY
}

# check_long <measured> <long-list>: a function over MAX_LINES fails unless the
# list carries it, and fails above its ceiling; a NOTE names a ceiling to lower
# or a line to delete. (The bash twin's check_long, on the same line format.)
check_long() {
  local all=$1 list=$2 lines file fn cap new=0 long=""
  local -A ceil=()
  while read -r file fn cap; do
    [[ -n "$cap" ]] && ceil["$file $fn"]=$cap
  done < <(sed -E 's/[[:space:]]*#.*//' <<<"$list")
  while read -r lines file fn; do
    [[ "$lines" == PARSE ]] && { fail "$file does not parse: the walk cannot measure it"; new=$((new + 1)); continue; }
    [[ -n "$lines" ]] || continue
    (( lines > MAX_LINES )) || continue
    long+="$file $fn $lines"$'\n'
    cap=${ceil["$file $fn"]:-}
    if [[ -z "$cap" ]]; then
      fail "$file $fn is $lines lines (> $MAX_LINES): split it into named steps"; new=$((new + 1))
    elif (( lines > cap )); then
      fail "$file $fn is $lines lines, over its LONG ceiling $cap: split it into named steps, never raise the ceiling"; new=$((new + 1))
    fi
  done <<<"$all"
  (( new == 0 )) && pass "no function over $MAX_LINES lines outside LONG or over its ceiling ($(grep -c . <<<"$long") listed)"
  while read -r file fn cap; do
    [[ -n "$cap" ]] || continue
    lines=$(awk -v k="$file $fn" '$1" "$2 == k { print $3 }' <<<"$long")
    if [[ -z "$lines" ]]; then
      echo "NOTE LONG: '$file $fn' is no longer over $MAX_LINES lines (or is gone) - delete its line"
    elif (( lines < cap )); then
      echo "NOTE LONG: '$file $fn' is $lines lines, under its ceiling $cap - lower the ceiling to $lines"
    fi
  done < <(sed -E 's/[[:space:]]*#.*//' <<<"$list")
}

command -v python3 >/dev/null || { echo "FAIL: python3 not found: the walk cannot run"; exit 1; }
mapfile -t files < <(git -C "$APP_ROOT" ls-files '*.py' 2>/dev/null \
  | grep -vE '(^|/)tests/|(^|/)\.specify/|^csi-spl-doc/' | sort)
all=$(measure "$APP_ROOT" "${files[@]}")
n=$(grep -cvE '^PARSE ' <<<"$all")
[[ $n -ge 1000 ]] && pass "the walk measured $n functions in ${#files[@]} files" || fail "measured only $n functions in ${#files[@]} files: the walk is broken, not the code"
check_long "$all" "$LONG"

# Control: one known file of each walked tree is in the list (a dropped tree
# or a broken ls-files passes vacuously otherwise), and the excluded trees are not.
for want in csi-spl-iac/src/bash/scripts/sa-usage-report.py csi-spl-orc/src/bash/scripts/m3-e2e.py; do
  [[ " ${files[*]} " == *" $want "* ]] && pass "CONTROL: the walk lists $want" || fail "CONTROL: the walk does not list $want"
done
bad=$(printf '%s\n' "${files[@]}" | grep -cE '(^|/)tests/|(^|/)\.specify/|^csi-spl-doc/')
[[ "$bad" == 0 ]] && pass "CONTROL: no tests/, .specify/ or csi-spl-doc/ file is walked" || fail "CONTROL: $bad excluded files walked"

# Fixtures: a def of <n> lines (def line + n-1 body lines), plain, nested in a
# class, and nested in a function.
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pydef() {  # <name> <lines> [indent]
  local i ind=${3:-}
  echo "${ind}def $1():"
  for ((i = 0; i < $2 - 1; i++)); do echo "${ind}    x = $i"; done
}

# Control: the measure counts known functions right, with qualified names.
{ pydef a 4; echo 'class C:'; pydef m 3 '    '; echo 'def outer():'; pydef inner 2 '    '; echo '    return inner'; } >"$T/k.py"
got=$(measure "$T" k.py)
[[ "$got" == $'4 k.py a\n3 k.py C.m\n4 k.py outer\n2 k.py outer.inner' ]] && pass "CONTROL: a 4-line def, a 3-line method and a nested def measure right" || fail "CONTROL: measured '$got'"

# Red control: an unlisted 76-line function fails, 75 passes.
pydef big 76 >"$T/b76.py"; pydef big 75 >"$T/b75.py"
out=$(check_long "$(measure "$T" b76.py)" "")
[[ "$out" == *"FAIL: b76.py big is 76 lines (> 75)"* ]] && pass "CONTROL: an unlisted 76-line function fails" || fail "CONTROL: 76 lines did not fail: $out"
out=$(check_long "$(measure "$T" b75.py)" "")
[[ "$out" != *FAIL* ]] && pass "CONTROL: a 75-line function passes" || fail "CONTROL: 75 lines failed: $out"

# Red control: a listed function one line over its ceiling fails, at the
# ceiling passes, one line under prints the NOTE to lower it; a listed line
# whose function is gone prints the NOTE to delete it.
pydef g 91 >"$T/g91.py"; pydef g 90 >"$T/g90.py"; pydef g 89 >"$T/g89.py"
out=$(check_long "$(measure "$T" g91.py)" "g91.py g 90")
[[ "$out" == *"FAIL: g91.py g is 91 lines, over its LONG ceiling 90"* ]] && pass "CONTROL: a listed function grown 1 line past its ceiling fails" || fail "CONTROL: ceiling+1 did not fail: $out"
out=$(check_long "$(measure "$T" g90.py)" "g90.py g 90")
[[ "$out" != *FAIL* && "$out" != *NOTE* ]] && pass "CONTROL: a listed function at its ceiling passes" || fail "CONTROL: at the ceiling: $out"
out=$(check_long "$(measure "$T" g89.py)" "g89.py g 90")
[[ "$out" != *FAIL* && "$out" == *"lower the ceiling to 89"* ]] && pass "CONTROL: a listed function under its ceiling prints the NOTE" || fail "CONTROL: under the ceiling: $out"
out=$(check_long "$(measure "$T" b75.py)" "b75.py gone 90")
[[ "$out" != *FAIL* && "$out" == *"'b75.py gone' is no longer over 75 lines"*"delete its line"* ]] && pass "CONTROL: a stale LONG line prints the NOTE" || fail "CONTROL: stale line: $out"

# Red control: a file that does not parse fails, never passes as 0 functions.
printf 'def broken(:\n    pass\n' >"$T/bad.py"
out=$(check_long "$(measure "$T" bad.py)" "")
[[ "$out" == *"FAIL: bad.py does not parse"* ]] && pass "CONTROL: an unparsable file fails" || fail "CONTROL: unparsable file: $out"

[[ "$fails" -eq 0 ]] && echo "PASS: all $(basename "$0") assertions"
exit "$fails"
