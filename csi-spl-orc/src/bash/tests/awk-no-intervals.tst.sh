#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: no awk program in the tree uses a {n} / {m,n} regex interval
# (SPL-8323). The mawk of Debian 12 (1.3.4 20200120) reads the braces as
# text, so such a pattern matches nothing and says nothing: the land queue's
# and the land slot's pick (SPL-8258) both stuck at entry 000001. Write the
# class out ([0-9][0-9]) or use length(). The scan is awk_interval_hits
# (trad-awk-wrap.inc.sh), over every tracked *.sh, *.bash, *.awk and run.
#   1. this tree has none
#   2. RED controls on a fixture git tree: the land queue's old line, a
#      multi-line program, a -v literal, a -v "$VAR" set above, an .awk file;
#      each is named with its line
#   3. what must pass: the same counts in grep, sed and [[ =~ ]], in a
#      comment, the written-out class, ${1} in a program, an escaped \{6\}, a
#      same-named variable of another function, another variable set on the
#      same line, a probe of the trad-awk wrapper
#   4. a tree it cannot scan is rc 2, never a pass
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
# shellcheck source=trad-awk-wrap.inc.sh
source "$TEST_DIR/trad-awk-wrap.inc.sh"

# 1. the tree
out="$(awk_interval_hits "$APP_ROOT")"; rc=$?
[[ "$rc" == 0 && -z "$out" ]] && pass "1. no awk regex interval in the tree" \
  || fail "1. awk regex intervals (rc $rc): write the class out, or use length(): $out"

# 2. RED controls. This file is scanned by case 1 too, so a fixture spells an
# interval @n@ and fx writes it as {n}.
fx() { sed -E 's/@([0-9]+,?[0-9]*)@/{\1}/g'; }
F="$T/fx"; mkdir -p "$F"; git init -q "$F"
red() {  # <label> <file> <line> (the content on stdin)
  local out rc
  fx >"$F/$2"; git -C "$F" add "$2"
  out="$(awk_interval_hits "$F")"; rc=$?
  [[ "$rc" == 1 && "$out" == "$2:$3: "* && "$(wc -l <<<"$out")" == 1 ]] && pass "2. RED: $1" || fail "2. $1 (rc $rc): $out"
  git -C "$F" rm -qf "$2"
}
red "the land queue's old pick" q.sh 1 <<'EOS'
top="$(git for-each-ref refs/land-queue/ | awk '/^[0-9]@6@$/ && $0 > t { t = $0 } END { print t }')"
EOS
red "a multi-line program" m.sh 4 <<'EOS'
awk -F'\t' -v id="$1" '
  $1 == id { n++ }
  # the stamp
  $2 ~ /^[0-9]@8,@T/ { print $2 }' "$f"
EOS
red "a -v literal" v.sh 2 <<'EOS'
f=x
awk -v rx='^[a-z]@1,80@$' '$0 ~ rx' "$f"
EOS
red "a -v variable set above" w.sh 1 <<'EOS'
RX='^[a-z]@1,80@$'
awk -v rx="$RX" '$0 ~ rx' "$f"
EOS
red "an .awk file" p.awk 2 <<'EOS'
BEGIN { n = 0 }
/^[0-9a-f]@40@$/ { n++ }
EOS

# 3. what must pass
fx >"$F/ok.sh" <<'EOS'
# awk '/^[0-9]@6@$/' matches nothing on an old mawk
a() { local re='^[0-9]@6@$'; [[ "$1" =~ $re ]]; }
b() { local re='^[0-9]+$'; awk -v re="$re" '$0 ~ re' "$1" | grep -E '^[0-9]@6@$' | sed -E 's/[0-9]@2@$//'; }
c() { local tick="$1" re='^[a-z]@3@$'; [[ "$2" =~ $re ]] || awk -v w="$tick/win" '$1 == w' "$f"; }
awk '/^[0-9][0-9]$/ && length($0) == 2 { print }' "$f"; echo "$x" | grep -oE 'a@2@'
awk "/^${1}\$/ { print }" "$f"
awk '/^\{6\}$/' "$f"
"$T/trad-awk/awk" '/^[0-9]@6@$/' "$f"
EOS
git -C "$F" add ok.sh
out="$(awk_interval_hits "$F")"; rc=$?
[[ "$rc" == 0 && -z "$out" ]] && pass "3. grep, sed, [[ =~ ]], a comment, \${1}, an escaped brace and a wrapper probe pass" || fail "3. (rc $rc): $out"

# 4. a tree it cannot scan
mkdir -p "$T/empty"; git init -q "$T/empty"
out="$(awk_interval_hits "$T/empty")"; rc=$?
[[ "$rc" == 2 ]] && pass "4. a tree with no shell file -> rc 2" || fail "4. empty tree (rc $rc): $out"
out="$(awk_interval_hits "$T/nowhere" 2>&1)"; rc=$?
[[ "$rc" == 2 ]] && pass "4. no such tree -> rc 2" || fail "4. no tree (rc $rc): $out"

echo "awk-no-intervals: $fails failure(s)"
[[ "$fails" == 0 ]]
