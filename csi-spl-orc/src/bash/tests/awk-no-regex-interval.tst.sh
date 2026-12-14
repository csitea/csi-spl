#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: no {n}, {n,} or {n,m} interval in an awk regex anywhere in the
# repo's shell code (SPL-8000). mawk 1.3.4 20200120 (Debian 12's awk) has no
# interval support: `/^[0-9]{6}$/` matches nothing there, so a script reads an
# empty value and goes on (spl-land-slot's claim always asked for 000001 and
# ended FATAL). gawk and newer mawk builds do match, so a run on another box
# proves nothing: the check is static.
#   Scanner: csi-spl-orc/src/bash/scripts/awk-regex-interval-scan.py (what it
#   reads and what it cannot see: its header).
#   Scanned: every git-tracked file of the repo that names awk, minus the
#   non-shell kinds (md, py, go, ts, vue, json, mjs, js, txt, tsv) and this
#   file (its fixtures plant intervals on purpose), plus every *.awk file.
#   Fixture cases: a one-line /re/, a multi-line program, a `~ "string"`, a
#   -v regex value, a -v regex from a shell variable, a spliced '"$RX"', a
#   *.awk file, gawk / mawk command words, each FAIL; grep -E, sed -E,
#   bash [[ =~ ]], a -v value not used as a regex, the spelled-out form, an
#   escaped \{3\}, a comment line and division after a name each PASS.
#   Red control: a copy of a real site with its interval put back FAILs.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
SCAN="$PROJ_ROOT/src/bash/scripts/awk-regex-interval-scan.py"

# scan_case <name> <want: hit|clean> <file name> <content>
scan_case() {
  local name="$1" want="$2" f="$T/$3" out rc
  printf '%s\n' "$4" >"$f"
  out="$(python3 "$SCAN" "$f" 2>&1)"; rc=$?
  if [[ "$want" == hit && $rc -eq 1 && -n "$out" ]] || [[ "$want" == clean && $rc -eq 0 && -z "$out" ]]; then
    pass "$name"
  else
    fail "$name: want $want, rc=$rc out=[$out]"
  fi
  rm -f "$f"
}

# --- the repo has none ---------------------------------------------------------
mapfile -t files < <(git -C "$APP_ROOT" grep -lIE '\b[gmn]?awk\b' -- . \
  ':!*.md' ':!*.py' ':!*.go' ':!*.ts' ':!*.vue' ':!*.json' ':!*.mjs' ':!*.js' ':!*.txt' ':!*.tsv' \
  ':!csi-spl-orc/src/bash/tests/awk-no-regex-interval.tst.sh'
  git -C "$APP_ROOT" ls-files -- '*.awk')
if ((${#files[@]} < 100)); then
  fail "repo scan: only ${#files[@]} files name awk (git grep failed?)"
else
  out="$(cd "$APP_ROOT" && python3 "$SCAN" "${files[@]}" 2>&1)"; rc=$?
  if ((rc == 0)); then
    pass "repo scan: no awk regex interval in ${#files[@]} files"
  else
    fail "repo scan (rc=$rc): spell the class out or test length(); why: old mawk has no {n}"$'\n'"$out"
  fi
fi

# --- caught ----------------------------------------------------------------
# shellcheck disable=SC2016  # awk and shell text, not expanded here
{
scan_case "one-line /re/" hit a.sh "x=\$(awk '/^[0-9]{6}\$/ && \$0 > t { t = \$0 } END { print t }')"
scan_case "{n,} and {n,m}" hit b.sh "awk -F'\\t' '\$2 ~ /^a{2,}\$/ || \$3 ~ /b{1,3}/'"
scan_case "multi-line program" hit c.sh "awk -v OFS='\\t' '
  NR > 1 {
    if (\$6 !~ /^[0-9]{8}T[0-9]{6}Z\$/) extra = \$6
  }' f"
scan_case "line number of a multi-line hit" hit c2.sh "awk '
  { a = 1 }
  /x{3}/ { b = 1 }'"
out="$(printf '%s\n' "awk '" "  { a = 1 }" "  /x{3}/ { b = 1 }'" >"$T/c3.sh"; python3 "$SCAN" "$T/c3.sh")"
[[ "$out" == "$T/c3.sh:3: /x{3}/" ]] && pass "hit names line 3" || fail "hit line: [$out]"
scan_case "string regex after ~" hit d.sh "awk '\$1 ~ \"^[a-z]{3}\$\" { print }'"
scan_case "match() with a /re/" hit e.sh "awk 'match(\$0, /[0-9]{4}/) { print }'"
scan_case "-v regex value" hit f.sh "awk -v rx='^[0-9]{6}\$' '\$0 ~ rx'"
scan_case "-v regex from a shell var" hit g.sh "MY_RX='^[a-z]{1,80}\$'
f() { awk -v rx=\"\$MY_RX\" '{ sub(/\\r\$/, \"\") } \$0 ~ rx && !seen[\$0]++'; }"
scan_case "spliced shell var" hit h.sh "rx='[0-9]{2}'
awk '\$1 ~ /'\"\$rx\"'/'"
scan_case "gawk word" hit i.sh "gawk '/z{2}/'"
scan_case "mawk after a pipe" hit j.sh "ls | mawk '/^[a-f]{8}/ { n++ }'"
scan_case "*.awk file" hit k.awk '$5 ~ /^[0-9]{3}$/ { print }'
scan_case "continued line before the program" hit l.sh "awk -F'\\t' \\
  -v a=1 \\
  '\$1 ~ /q{2}/'"

# --- not awk, or no interval: clean ------------------------------------------
scan_case "grep -E interval" clean m.sh "grep -E '^[0-9]{6}\$' f | awk '{ print \$1 }'"
scan_case "sed -E interval" clean n.sh "sed -E 's/[0-9]{3}/x/' f; awk '{ print }' f"
scan_case "bash =~ interval" clean o.sh "[[ \$x =~ ^[0-9]{6}\$ ]] && awk 'NF' f"
scan_case "-v value not a regex" clean p.sh "id='[0-9]{8}'
awk -v id=\"\$id\" '\$1 == id { print }' f"
scan_case "spelled-out form" clean q.sh "awk '/^[0-9][0-9][0-9][0-9][0-9][0-9]\$/ && length(\$0) == 6'"
scan_case "escaped brace" clean r.sh "awk '/a\\{3\\}/'"
scan_case "comment line" clean s.sh "# awk '/^[0-9]{6}\$/' was the old form
awk 'NF'"
scan_case "division, then a block" clean t.sh "awk '{ x = a / 2; y = b / 3 } NR==1{1}'"
scan_case "brace expansion near awk" clean u.sh "for i in {1..3}; do awk '{ print }' f\$i; done"
scan_case "awk -f, no inline program" clean v.sh "awk -f prog.awk '{3}'"
scan_case "awk as part of a word" clean w.sh "echo nawkward; gawk_rx='a{2}'"
}

# --- red control: a real site with its interval put back ---------------------
site="$PROJ_ROOT/src/bash/run/spl-land-slot.func.sh"
sed 's#\[0-9\]\[0-9\]\[0-9\]\[0-9\]\[0-9\]\[0-9\]\$/#[0-9]{6}$/#' "$site" >"$T/planted.sh"
if cmp -s "$site" "$T/planted.sh"; then
  fail "red control: the plant changed nothing (did spl-land-slot.func.sh move?)"
else
  out="$(python3 "$SCAN" "$T/planted.sh")"; rc=$?
  [[ $rc -eq 1 && "$out" == *'/^[0-9]{6}$/'* ]] && pass "red control: the land-slot interval put back is caught" \
    || fail "red control: rc=$rc out=[$out]"
  python3 "$SCAN" "$site" >/dev/null && pass "control: the real land-slot file is clean" \
    || fail "control: the real land-slot file is not clean"
fi

# --- the scanner fails loud -----------------------------------------------------
python3 "$SCAN" "$T/no-such-file.sh" >/dev/null 2>&1; rc=$?
((rc == 2)) && pass "unreadable file -> exit 2" || fail "unreadable file -> rc=$rc, want 2"
python3 "$SCAN" >/dev/null 2>&1; rc=$?
((rc == 2)) && pass "no args -> exit 2" || fail "no args -> rc=$rc, want 2"

((fails == 0)) && echo "awk-no-regex-interval: PASS" || echo "awk-no-regex-interval: FAIL ($fails)"
exit $((fails > 0))
