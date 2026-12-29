#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_tpl_gen writes <env>.env.json only when a value changed
#          (_tpl_gen_write_json, SPL-5199). The prune cron's push ran the
#          pre-push cnf part in the main checkout every hour; the box's yq
#          printed 1.0 as 1, and the rewrite of an equal file dirtied it.
#   1. equal values, other number formatting -> the file keeps its bytes
#   2. a changed value -> the file is rewritten with it
#   3. no file yet -> written
#   CONTROL: a file that is not JSON -> rewritten (the compare must not pass
#   on a jq error)
#   4. one other value changed -> only its lines change; every number whose
#      value did not change keeps its form (SPL-10047), on any yq: the stub
#      below prints numbers short (1.0 as 1), as the yq 4.43.1 of a box does
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# shellcheck source=/dev/null
source "$PROJ_ROOT/src/bash/run/tpl-gen.func.sh"
# shellcheck source=/dev/null
source "$PROJ_ROOT/lib/bash/funcs/require-bin.func.sh"
do_log() { echo "$*"; }

printf 'env:\n  rate: 1.0\n  price: 5.00\n  pcts: [0.5, 1.0]\n' >"$T/in.yaml"
# compact, one line: no yq version prints it this way
committed='{"env":{"rate":1.0,"price":5.00,"pcts":[0.5,1.0]}}'

printf '%s\n' "$committed" >"$T/eq.json"
_tpl_gen_write_json "$T/in.yaml" "$T/eq.json"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/eq.json")" == "$committed" ]] \
  && pass "equal values: the file keeps its bytes" || fail "equal values: rc=$rc, rewritten to $(tr -d ' \n' <"$T/eq.json")"

printf '%s\n' '{"env":{"rate":0.5,"price":5.00,"pcts":[0.5,1.0]}}' >"$T/chg.json"
_tpl_gen_write_json "$T/in.yaml" "$T/chg.json"; rc=$?
[[ $rc -eq 0 ]] && jq -e '.env.rate == 1' "$T/chg.json" >/dev/null \
  && pass "a changed value: rewritten" || fail "a changed value: rc=$rc, $(tr -d ' \n' <"$T/chg.json")"

_tpl_gen_write_json "$T/in.yaml" "$T/new.json"; rc=$?
[[ $rc -eq 0 ]] && jq -e '.env.price == 5' "$T/new.json" >/dev/null \
  && pass "no file yet: written" || fail "no file yet: rc=$rc"

echo 'not json' >"$T/bad.json"
_tpl_gen_write_json "$T/in.yaml" "$T/bad.json"; rc=$?
[[ $rc -eq 0 ]] && jq -e '.env.rate == 1' "$T/bad.json" >/dev/null \
  && pass "control: a file that is not JSON is rewritten" || fail "control: not-JSON file kept: $(cat "$T/bad.json")"

# --- 4. one changed value never rewrites the other numbers --------------------
yq() { command yq "$@" | sed -E 's/(: |^ +)(-?[0-9]+)\.0+(,?)$/\1\2\3/; s/(: |^ +)(-?[0-9]+\.[0-9]*[1-9])0+(,?)$/\1\2\3/'; }
cat >"$T/one.json" <<'J'
{
  "rate": 1.0,
  "gone": 7.0,
  "alt": 0.10,
  "exp": 1e3,
  "big": 9007199254740993,
  "ver": "1.0",
  "tricky \"2.0\", 3.0": 4.0,
  "pcts": [
    0.5,
    1.0
  ],
  "vendors": [
    {
      "name": "a",
      "max": 5.00
    }
  ],
  "hosts": [
    "t1"
  ],
  "price": 5.00
}
J
# writes <name>.json from one.json and the yaml on stdin; its diff in $d
one() {
  cat >"$T/$1.yaml"; cp "$T/one.json" "$T/$1.json"
  _tpl_gen_write_json "$T/$1.yaml" "$T/$1.json"; rc=$?
  d=$(diff "$T/one.json" "$T/$1.json" | grep '^[<>]' | tr -s ' ' | tr '\n' '|')
}
same='alt: 0.10
exp: 1000
big: 9007199254740993
ver: "1.0"
"tricky \"2.0\", 3.0": 4.0
'
one grow <<<"rate: 1.0
gone: 7.0
${same}pcts: [0.5, 1.0]
vendors: [{name: a, max: 5.00}]
hosts: [t1, newt]
price: 5.00"
[[ $rc -eq 0 && "$d" == '< "t1"|> "t1",|> "newt"|' ]] \
  && pass "a list grows by one entry: only its lines change" || fail "list grows: rc=$rc, $d"
# rate changed to a round number, gone removed, price moved up, extra new, and
# an entry put in FRONT of two number lists
one mix <<<"price: 5.00
rate: 2.0
${same}pcts: [3.0, 0.5, 1.0]
vendors: [{name: b, max: 6.00}, {name: a, max: 5.00}]
hosts: [t1]
extra: 8.0"
nums=$(grep -oE '(: |^ +)[0-9][0-9.e]*' "$T/mix.json" | tr -d ': ' | tr '\n' ' ')
[[ $rc -eq 0 && "$nums" == '5.00 2 0.10 1e3 9007199254740993 4.0 3 0.5 1.0 6 5.00 8 ' ]] \
  && pass "changed and new numbers as yq prints them, moved and shifted ones keep their form" || fail "mix: rc=$rc, $nums"
grep -qF '"ver": "1.0"' "$T/mix.json" && jq -en --slurpfile a "$T/mix.json" --argjson b "$(yq -o json . "$T/mix.yaml")" '$a[0] == $b' >/dev/null \
  && pass "a string that looks like a number stays a string; the file holds the yaml's values" || fail "mix values: $(cat "$T/mix.json")"
unset -f yq

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
